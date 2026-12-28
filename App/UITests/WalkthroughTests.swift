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
        XCTAssertTrue(pane.label.contains("Needs you"))
        pause(1)
        save("sessions")
        pane.tap()

        // The pane waits, so esc is among the quick replies and nowhere else.
        let escape = app.buttons["reply-esc"]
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
        pause(1)
        if !app.keyboards.firstMatch.exists { showKeyboard() }
        app.typeText("echo again-$((8*8))\n")
        pause(1)
        save("again")

        try pasteAsksFirst()
        aLinkPosingAsASavedMacIsStopped()
        saveAppSwitcher()
    }

    /// Beside the quick replies the keys are one tap away, without a second
    /// esc, and the choice is remembered.
    private func foldsTheKeysWhileItNeedsYou() {
        let toggle = app.buttons["keys-toggle"]
        let up = app.buttons["key-Up"]
        XCTAssertFalse(up.exists, "the keys start folded")
        toggle.tap()
        XCTAssertTrue(up.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["key-Escape"].exists, "one esc")
        save("keys")
        app.buttons["Next Pane"].tap()
        XCTAssertTrue(toggle.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["key-Escape"].exists, "esc is back among the keys")
        app.buttons["Previous Pane"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(up.exists, "still out")
        toggle.tap()
        XCTAssertTrue(up.waitForNonExistence(timeout: 5))
        pause(1)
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
            guard app.keyboards.firstMatch.exists else { return }
            app.navigationBars.buttons["Hide Keyboard"].firstMatch.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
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
        let switcher = app.buttons["pane-switcher"]
        XCTAssertEqual(zoom.label, "Zoom Out to All Panes", "a pane opens full screen")
        zoom.tap()
        XCTAssertTrue(app.buttons["Zoom In to This Pane"].waitForExistence(timeout: 5))
        pause(1)
        save("all-panes")
        zoom.tap()
        XCTAssertTrue(app.buttons["Zoom Out to All Panes"].waitForExistence(timeout: 5))
        let start = try XCTUnwrap(switcher.value as? String)
        XCTAssertTrue(start.contains("Needs you"), "the state is spoken: \(start)")
        app.buttons["Next Pane"].tap()
        expect(switcher, toHaveValueOtherThan: start)
        XCTAssertEqual(zoom.label, "Zoom Out to All Panes", "the next pane is full screen too")
        app.buttons["Previous Pane"].tap()
        let back = expectation(for: NSPredicate(format: "value == %@", start), evaluatedWith: switcher)
        wait(for: [back], timeout: 5)
        pause(1)
    }

    private func expect(_ element: XCUIElement, toHaveValueOtherThan old: String) {
        wait(for: [expectation(for: NSPredicate(format: "value != %@", old), evaluatedWith: element)], timeout: 5)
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
