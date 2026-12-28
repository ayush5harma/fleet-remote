import XCTest

/// One walk through the app against the scratch host that scripts/ui-test.sh
/// starts: enrol the key, add the host by hand, confirm its key, read the list,
/// attach, type, lose the connection and get it back. The script then checks on
/// the host's side that what was typed arrived.
@MainActor
final class WalkthroughTests: XCTestCase {
    private var app: XCUIApplication!
    private var values: [String: String] = [:]

    override func setUp() async throws {
        continueAfterFailure = false
        values = ProcessInfo.processInfo.environment
        try XCTSkipIf(values["SCRATCH_DIR"] == nil, "run scripts/ui-test.sh")
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        app = XCUIApplication()
        app.launch()
    }

    func testPairAttachTypeAndReconnect() throws {
        let scratch = URL(filePath: values["SCRATCH_DIR"]!)
        let pane = try pair()
        // A Mac's row says the state in its words, the sidebar's card beside them.
        XCTAssertTrue(pane.label.contains("Needs you") || pane.value as? String == "Needs you")
        pause(1)
        save("sessions")
        if UIDevice.current.userInterfaceIdiom == .phone {
            // Back from the Mac's page, to the list of every Mac's sessions.
            app.navigationBars.buttons.element(boundBy: 0).tap()
            let card = app.buttons["waiting-Approve the release plan?"]
            XCTAssertTrue(card.waitForExistence(timeout: 10))
            try answersFromTheList()
            card.tap()
        } else {
            save("home")
            pane.tap()
        }

        // The pane waits, so esc is among the quick replies. A low window has no
        // room for those over its keyboard, and esc is a key there.
        let escape = app.buttons.matching(NSPredicate(format: "identifier IN {'reply-esc', 'key-Escape'}")).firstMatch
        XCTAssertTrue(escape.waitForExistence(timeout: 10))
        waitUntilEnabled(escape)
        pause(1)
        save("terminal")
        try movesBetweenPanes()
        try widensANarrowWindow()
        foldsTheKeysWhileItNeedsYou()

        // An agent's pane opens with the message field.
        let composer = app.textViews["composer"]
        composer.tap()
        composer.typeText("echo composed-$((3*4))")
        save("composer")
        app.buttons["composer-send"].tap()
        pause(1)
        XCTAssertEqual(composer.value as? String ?? "", "")
        putsTheControlsAway(composer)
        // The way to typing into the terminal is among the keys, or beside the
        // message where the keyboard leaves no room for them: an iPad on its side.
        if !app.buttons["input-mode"].exists { app.buttons["keys-toggle"].tap() }
        XCTAssertTrue(app.buttons["input-mode"].waitForExistence(timeout: 5))
        for round in 1...4 {
            app.buttons["input-mode"].tap()
            XCTAssertTrue(composer.waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard moves on to the terminal")
            try measure()
            guard round < 4 else { break }
            app.buttons["input-mode"].tap()
            XCTAssertTrue(composer.waitForExistence(timeout: 5))
            try measure()
            XCTAssertTrue(app.keyboards.firstMatch.exists, "and back to the message")
        }
        try measure()
        app.typeText("echo typed-$((6*7))\n")
        // Control applies to the next key only: this must interrupt sleep, and
        // the line after it must arrive as plain text.
        app.typeText("sleep 600\n")
        app.buttons["key-Control"].tap()
        app.typeText("c")
        app.typeText("echo after-$((7*7))\n")
        app.buttons["key-Up"].tap()
        app.buttons["key-Return"].tap()
        pause(1)
        save("typing")

        try "now".write(to: scratch.appending(path: "drop"), atomically: true, encoding: .utf8)
        let lost = app.staticTexts["Connection lost. Reconnecting."]
        XCTAssertTrue(lost.waitForExistence(timeout: 20))
        save("reconnecting")
        XCTAssertTrue(lost.waitForNonExistence(timeout: 40))
        waitUntilEnabled(escape)
        if UIDevice.current.userInterfaceIdiom == .pad {
            // The list beside it says so too, without waiting out its own pause.
            let connected = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Connected'")).firstMatch
            XCTAssertTrue(connected.waitForExistence(timeout: 5), "the list is back with the terminal")
        }
        pause(1)
        if !app.keyboards.firstMatch.exists { showKeyboard() }
        app.typeText("echo again-$((8*8))\n")
        pause(1)
        save("again")

        try pasteAsksFirst()
        offersTheNextOne()
        aLinkPosingAsASavedMacIsStopped()
        saveAppSwitcher()
    }

    /// Enrols the app's key and adds the scratch host. Returns the row of the
    /// pane that waits.
    private func pair() throws -> XCUIElement {
        let scratch = URL(filePath: values["SCRATCH_DIR"]!)
        app.buttons["main-more"].firstMatch.tap()
        app.buttons["This Device's Key"].firstMatch.tap()
        let key = app.staticTexts["public-key"]
        XCTAssertTrue(key.waitForExistence(timeout: 10))
        try (key.label + "\n").write(to: scratch.appending(path: "authorized_keys"), atomically: false, encoding: .utf8)
        app.buttons["Done"].tap()

        app.buttons["Add a Mac"].firstMatch.tap()
        app.staticTexts["Type It In"].tap()
        fill("Address", "127.0.0.1")
        fill("User", values["SCRATCH_USER"]!)
        fill("Port", values["SCRATCH_PORT"]!)
        fill("Name", "example-mac")
        app.buttons["Add"].firstMatch.tap()

        let trust = app.buttons["Trust This Key"]
        XCTAssertTrue(trust.waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["fingerprint"].label, values["SCRATCH_FINGERPRINT"]!)
        save("trust")
        trust.tap()

        let pane = app.descendants(matching: .any)["pane-Approve the release plan?"].firstMatch
        XCTAssertTrue(pane.waitForExistence(timeout: 20))
        return pane
    }

    /// A session stays open, with what was written in it, through every turn,
    /// and on its side a phone keeps the terminal in sight. A fold as well,
    /// where XCUITest can move the hinge: the simulator of Xcode 27.3 refuses,
    /// so that step is asked for with TEST_RUNNER_FOLD=1.
    func testTurningKeepsTheSession() throws {
        // On its side, an iPad mini's form cannot be filled from here.
        XCUIDevice.shared.orientation = .portrait
        let row = try pair()
        row.tap()
        let composer = app.textViews["composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 20))
        composer.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        let draft = "half a message"
        app.typeText(draft)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let ways: [(String, UIDeviceOrientation)] =
            isPad
            ? [("left", .landscapeLeft), ("upside-down", .portraitUpsideDown), ("right", .landscapeRight), ("upright", .portrait)]
            : [("left", .landscapeLeft), ("upright", .portrait), ("right", .landscapeRight), ("upright-again", .portrait)]
        for (name, way) in ways {
            XCUIDevice.shared.orientation = way
            // A Pro Max on its side is a wide window, and the screen is new.
            let back = expectation(for: NSPredicate { _, _ in MainActor.assumeIsolated { self.keyboardTakesRoom } }, evaluatedWith: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 10), .completed, "the keyboard stays, \(name)")
            try keepsTheSession(draft, "typing-\(name)")
        }
        // Without the keyboard, and with the keys out.
        putsTheKeyboardDown()
        app.buttons["keys-toggle"].tap()
        XCTAssertTrue(app.buttons["key-Up"].waitForExistence(timeout: 5))
        for (name, way) in ways {
            XCUIDevice.shared.orientation = way
            pause(1)
            // The simulator counts XCUITest's typing as a hardware keyboard,
            // and with one the app gives a new screen the focus.
            if keyboardTakesRoom { putsTheKeyboardDown() }
            try keepsTheSession(draft, "keys-\(name)")
            XCTAssertTrue(app.buttons["key-Up"].exists, "the keys stay out, \(name)")
        }
        app.buttons["keys-toggle"].tap()
        // A sheet of the terminal's stays open while the screen is made anew.
        app.buttons["terminal-more"].tap()
        let options = app.collectionViews.buttons["Terminal Options"]
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        options.tap()
        for (name, way) in ways {
            XCUIDevice.shared.orientation = way
            pause(1)
            XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 10), "Terminal Options stays open, \(name)")
        }
        app.buttons["Done"].tap()
        XCTAssertTrue(composer.waitForExistence(timeout: 10))
        if values["FOLD"] != nil, #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge {
            for (name, angle) in [("open", CGFloat(3.14159)), ("half", 1.5708), ("closed", 0), ("open-again", 3.14159)] {
                hinge.angle = angle
                try keepsTheSession(draft, "fold-\(name)")
            }
        }
    }

    private func putsTheKeyboardDown() {
        // Where the system stands its bars on end, the button is not in one.
        let inRow = app.buttons["hide-keyboard"]
        (inRow.exists ? inRow : app.buttons["Hide Keyboard"].firstMatch).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
    }

    private func keepsTheSession(_ draft: String, _ name: String) throws {
        let composer = app.textViews["composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 10), "the session is open, \(name)")
        XCTAssertEqual(composer.value as? String, draft, "what was written stays, \(name)")
        try measure(into: "turns")
        let terminal = app.descendants(matching: .any)["terminal"].firstMatch.frame
        let window = app.windows.firstMatch.frame
        let low = window.height < 500
        print("\(name): window \(Int(window.width))x\(Int(window.height)), terminal \(Int(terminal.width))x\(Int(terminal.height))")
        save("turn-\(name)")
        if keyboardTakesRoom {
            let above = app.keyboards.firstMatch.frame.minY - window.minY
            // So is a wide window the keyboard leaves low: an iPad mini on
            // its side.
            if low || (above < 500 && terminal.width >= 544) {
                XCTAssertTrue(app.buttons["hide-keyboard"].isHittable, "the row puts the keyboard down, \(name)")
                XCTAssertGreaterThanOrEqual(terminal.height, above / 2, "half of what the keyboard leaves, \(name)")
            }
            XCTAssertTrue(app.buttons["composer-send"].isHittable, "Send is above the keyboard, \(name)")
        } else if low {
            XCTAssertGreaterThanOrEqual(terminal.height, window.height * 0.4, "two rows of controls, \(name)")
        }
    }

    /// Asked by tmux, the terminal view once answered that it had no rows, or
    /// one: large text over the keyboard leaves it no more. tmux 3.8 exits on
    /// that, and every session goes with it. Each look at the host here fails if
    /// the server is gone, and scripts/ui-test.sh checks that it is the same one.
    func testNoTextSizeEndsTheServer() throws {
        _ = try pair()
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let sizes = ["XS", "S", "M", "L", "XL", "XXL", "XXXL"] + ["M", "L", "XL", "XXL", "XXXL"].map { "Accessibility" + $0 }
        let chosen = values["TEXT_SIZES"].map { $0.split(separator: ",").map(String.init) } ?? sizes
        if isPad {
            for size in [chosen[0], chosen[chosen.count - 1]] {
                for way in [UIDeviceOrientation.landscapeLeft, .portrait] { try crowdsTheTerminal(at: size, held: way) }
            }
            XCUIDevice.shared.orientation = .landscapeLeft
            pause(2)
            // As small as iPadOS lets a window be, which it keeps from one run
            // to the next.
            let whole = app.windows.firstMatch.frame.size
            let edge = max(whole.width, whole.height)
            startAgain()
            // Straight up from the bottom would be the way to the Home Screen.
            resizeWindow(by: CGVector(dx: -edge * 0.4, dy: -60))
            resizeWindow(by: CGVector(dx: -edge, dy: -edge))
            let small = app.windows.firstMatch.frame.size
            XCTAssertTrue(small.width < whole.width / 2 && small.height < whole.height / 1.5, "the window is small: \(small)")
            for size in chosen { try crowdsTheTerminal(at: size, held: .landscapeLeft) }
            startAgain()
            resizeWindow(by: CGVector(dx: edge, dy: edge))
        } else {
            for size in chosen { for way in [UIDeviceOrientation.portrait, .landscapeLeft] { try crowdsTheTerminal(at: size, held: way) } }
        }
        // The largest letters in the terminal as well.
        try crowdsTheTerminal(at: chosen[chosen.count - 1], held: .portrait, terminalFont: 28)
        try crowdsTheTerminal(at: chosen[chosen.count - 1], held: .landscapeLeft, terminalFont: 28)
        XCUIDevice.shared.orientation = .portrait
    }

    private func crowdsTheTerminal(at size: String, held way: UIDeviceOrientation, terminalFont: Int? = nil) throws {
        app.terminate()
        // A window that iPadOS lets float keeps its size only while it is held
        // the same way.
        if UIDevice.current.userInterfaceIdiom == .phone { XCUIDevice.shared.orientation = .portrait }
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size]
        if let terminalFont { app.launchArguments += ["-terminalFontSize", String(terminalFont)] }
        app.launch()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier ENDSWITH %@", "Approve the release plan?")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        for _ in 0..<6 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        let composer = app.textViews["composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 20))
        composer.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        // As tall as the field gets.
        app.typeText(String(repeating: "a longer message ", count: 14))
        let name = "crowded-\(size)-\(way == .portrait ? "portrait" : "landscape")\(terminalFont.map { "-\($0)" } ?? "")"
        XCUIDevice.shared.orientation = way
        pause(1)
        // A turn can put the keyboard down.
        if !keyboardTakesRoom { composer.tap() }
        for _ in 0..<20 where !keyboardTakesRoom { pause(0.5) }
        XCTAssertTrue(keyboardTakesRoom, "the keyboard is up, \(name)")
        var seen = [try measure(into: "crowded")]
        save(name)
        XCTAssertTrue(keyboardTakesRoom, "the keyboard is still up, \(name)")
        // What was written can be sent, and the title is not written over.
        XCTAssertTrue(app.buttons["composer-send"].isHittable, "Send is above the keyboard, \(name)")
        let bar = app.navigationBars.allElementsBoundByIndex.map(\.frame.maxY).max() ?? 0
        let highest = min(composer.frame.minY, app.buttons["reply-esc"].exists ? app.buttons["reply-esc"].frame.minY : .infinity)
        XCTAssertGreaterThanOrEqual(highest, bar - 4, "the controls stay under the title, \(name)")
        // The keys out, the keys instead of the field, and back.
        let toggle = app.buttons["keys-toggle"]
        let mode = app.buttons["input-mode"]
        if toggle.exists, !mode.exists { toggle.tap() }
        seen.append(try measure(into: "crowded"))
        XCTAssertTrue(mode.isHittable, "the other way of typing is above the keyboard, \(name)")
        mode.tap()
        seen.append(try measure(into: "crowded"))
        mode.tap()
        if toggle.exists, app.buttons["key-Up"].exists { toggle.tap() }
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCUIDevice.shared.orientation = .portrait
            pause(1)
            seen.append(try measure(into: "crowded"))
        }
        print("\(name): \(seen.joined(separator: "; "))")
    }

    /// One that iOS put away for a hardware keyboard exists as well.
    private var keyboardTakesRoom: Bool {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return false }
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").frame
        return keyboard.frame.intersection(screen).height > 120
    }

    /// At the first screen and without a keyboard.
    private func startAgain() {
        app.terminate()
        app.launchArguments = []
        app.launch()
        pause(3)
    }

    /// Drags the lower right corner.
    private func resizeWindow(by distance: CGVector) {
        let corner = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -6, dy: -6))
        corner.press(forDuration: 0.2, thenDragTo: corner.withOffset(distance))
        pause(3)
        save("window-\(Int(app.windows.firstMatch.frame.width))x\(Int(app.windows.firstMatch.frame.height))")
    }

    /// One tap on a card sends one key to its pane, which scripts/ui-test.sh
    /// looks for, and the same question takes no second one.
    private func answersFromTheList() throws {
        let one = app.buttons["Answer 1 to Fix the flaky test"]
        XCTAssertTrue(one.waitForExistence(timeout: 20), "the card shows what is asked, and the answers")
        waitUntilEnabled(one)
        pause(1)
        save("home")
        one.tap()
        XCTAssertTrue(app.staticTexts["Sent 1"].waitForExistence(timeout: 10))
        XCTAssertFalse(one.isEnabled, "the question is answered")
        try "1".write(to: URL(filePath: values["SCRATCH_DIR"]!).appending(path: "answered"), atomically: true, encoding: .utf8)
        save("answered")
    }

    /// The keys are one tap away, in place of the panes and without a second
    /// esc, and go away again.
    private func foldsTheKeysWhileItNeedsYou() {
        let toggle = app.buttons["keys-toggle"]
        let up = app.buttons["key-Up"]
        XCTAssertFalse(up.exists, "the keys start folded")
        toggle.tap()
        XCTAssertTrue(up.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["key-Escape"].exists, "one esc")
        XCTAssertFalse(app.buttons["pane-segment-3"].exists, "the keys take the panes' place")
        save("keys")
        toggle.tap()
        XCTAssertTrue(up.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["pane-segment-3"].waitForExistence(timeout: 5))
        pause(1)
    }

    /// A pane that waits for nothing shows who does, and one tap goes there.
    private func offersTheNextOne() {
        // A phone's keyboard takes the strip's place.
        if app.keyboards.firstMatch.exists { putsTheKeyboardDown() }
        app.buttons["pane-segment-4"].tap()
        let next = app.buttons["next-waiting"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        XCTAssertTrue(next.label.contains("Next: "), next.label)
        if UIDevice.current.userInterfaceIdiom == .phone { XCTAssertTrue(app.buttons["back-waiting"].exists) }
        save("next")
        next.tap()
        let terminal = app.descendants(matching: .any)["terminal"].firstMatch
        XCTAssertTrue(terminal.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["reply-esc"].waitForExistence(timeout: 10), "the next one waits")
        pause(1)
        save("next-opened")
    }

    /// Reading puts the controls away, by a key that works with the menu
    /// closed. The Keyboard button brings them back ready to type.
    private func putsTheControlsAway(_ composer: XCUIElement) {
        app.typeKey("\\", modifierFlags: .command)
        XCTAssertTrue(composer.waitForNonExistence(timeout: 5))
        chooseShowKeyboard()
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        pause(1)
        app.typeText("x")
        XCTAssertEqual(composer.value as? String, "x")
        app.typeText(XCUIKeyboardKey.delete.rawValue)
    }

    /// scripts/ui-test.sh compares the terminal's size with tmux's. Returns the
    /// line it added to the named file.
    @discardableResult
    private func measure(into name: String = "sizes") throws -> String {
        pause(1.5)
        let scratch = URL(filePath: values["SCRATCH_DIR"]!)
        let mark = scratch.appending(path: "measure")
        try name.write(to: mark, atomically: true, encoding: .utf8)
        for _ in 0..<20 where FileManager.default.fileExists(atPath: mark.path) { pause(0.3) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: mark.path))
        let lines = try String(contentsOf: scratch.appending(path: name), encoding: .utf8).split(separator: "\n")
        return try String(XCTUnwrap(lines.last))
    }

    /// An iPad window dragged narrow and wide again with a session open. That
    /// once left the terminal off the screen, and tmux at a width from the
    /// middle of the change.
    private func widensANarrowWindow() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        let terminal = app.descendants(matching: .any)["terminal"].firstMatch
        XCTAssertTrue(terminal.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch
        // The keyboard would cover the corner that the window is resized by, and
        // a new layout brings it up again.
        func hideKeyboard() {
            if app.keyboards.firstMatch.exists { putsTheKeyboardDown() }
        }
        func drag(by distance: CGFloat) {
            hideKeyboard()
            let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -6, dy: -6))
            corner.press(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: distance, dy: 0)))
            pause(3)
            hideKeyboard()
        }
        // iPadOS keeps a window's size from one run to the next.
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").frame
        let edge = max(screen.width, screen.height)
        if window.frame.width < edge * 0.9 { drag(by: edge) }
        let full = window.frame.width
        XCTAssertGreaterThan(full, edge * 0.9, "the window starts wide")
        let wide = try measure(into: "widths")
        drag(by: -full * 0.6)
        XCTAssertLessThan(window.frame.width, full / 2, "the window is narrow")
        XCTAssertTrue(terminal.waitForExistence(timeout: 5), "the terminal is in the narrow window")
        save("narrow")
        XCTAssertNotEqual(try measure(into: "widths"), wide)
        drag(by: full)
        XCTAssertTrue(terminal.waitForExistence(timeout: 5), "the terminal is back in the wide window")
        XCTAssertGreaterThan(terminal.frame.width, full / 2)
        save("widened")
        XCTAssertEqual(try measure(into: "widths"), wide)
    }

    private func movesBetweenPanes() throws {
        let zoom = app.buttons["pane-zoom"]
        let release = app.buttons["pane-segment-3"]
        let other = app.buttons["pane-segment-4"]
        XCTAssertEqual(zoom.label, "Zoom Out to All Panes", "a pane opens full screen")
        zoom.tap()
        XCTAssertTrue(app.buttons["Zoom In to This Pane"].waitForExistence(timeout: 5))
        pause(1)
        save("all-panes")
        zoom.tap()
        XCTAssertTrue(app.buttons["Zoom Out to All Panes"].waitForExistence(timeout: 5))
        XCTAssertTrue(release.isSelected)
        XCTAssertTrue(release.label.contains("Needs you"), "the state is spoken: \(release.label)")
        other.tap()
        waitUntilSelected(other)
        XCTAssertEqual(zoom.label, "Zoom Out to All Panes", "the next pane is full screen too")
        release.tap()
        waitUntilSelected(release)
        pause(1)
    }

    private func waitUntilSelected(_ element: XCUIElement) {
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
    }

    /// scripts/ui-test.sh put two commands on the clipboard.
    private func pasteAsksFirst() throws {
        let paste = app.buttons["Paste"].firstMatch
        paste.tap()
        let question = app.alerts["Paste 2 lines?"]
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        save("paste")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
        app.typeText("echo cancelled-$((9*9))\n")
        paste.tap()
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        question.buttons["Paste"].tap()
        pause(1)
    }

    private func aLinkPosingAsASavedMacIsStopped() {
        let key = "SHA256:" + String(repeating: "A", count: 43)
        XCUIDevice.shared.system.open(
            URL(string: "fleet-remote://pair?host=Example%20Mac&user=dev&tailscale.address=203.0.113.5&hostkey=\(key)")!)
        let open = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if open.waitForExistence(timeout: 5) { open.tap() }
        XCTAssertTrue(app.navigationBars["Not the Same Mac"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[values["SCRATCH_FINGERPRINT"]!].exists)
        XCTAssertTrue(app.staticTexts[key].firstMatch.exists)
        save("impostor")
        app.buttons["Add"].firstMatch.tap()
        let question = app.alerts["This May Not Be Your example-mac"]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        XCTAssertTrue(question.buttons["Add Anyway"].exists)
        save("impostor-again")
        question.buttons["Cancel"].tap()
        app.navigationBars.buttons["Cancel"].firstMatch.tap()
    }

    /// Only a picture: the switcher belongs to iOS.
    private func saveAppSwitcher() {
        pause(1)
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.999))
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        bottom.press(forDuration: 0.05, thenDragTo: middle, withVelocity: .slow, thenHoldForDuration: 1)
        pause(1)
        save("switcher")
    }

    private func showKeyboard() {
        chooseShowKeyboard()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
    }

    private func chooseShowKeyboard() {
        app.navigationBars.buttons["terminal-more"].firstMatch.tap()
        app.collectionViews.buttons["Show Keyboard"].firstMatch.tap()
    }

    private func fill(_ field: String, _ text: String) {
        let element = app.textFields["field-\(field)"]
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        // On a large iPhone the keyboard begins over the field after the next.
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists, element.frame.maxY > keyboard.frame.minY - 50 { app.swipeUp(velocity: .slow) }
        element.tap()
        element.typeText(text)
    }

    private func waitUntilEnabled(_ element: XCUIElement) {
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 20), .completed)
    }

    private func pause(_ seconds: TimeInterval) { _ = XCTWaiter.wait(for: [expectation(description: "")], timeout: seconds) }

    private func save(_ name: String) {
        guard let folder = values["SHOTS_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }
}
