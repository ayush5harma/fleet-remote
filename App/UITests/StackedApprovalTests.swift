import XCTest

/// Several requests at once, from two Macs; requests that are gone before an
/// answer; and how the app goes on listening by itself.
@MainActor
final class StackedApprovalTests: StandInTestCase {
    private var second: ScratchMac {
        ScratchMac(
            name: "second-mac", folder: scratch.appending(path: "second"), port: values["SECOND_PORT"]!,
            fingerprint: values["SECOND_FINGERPRINT"]!)
    }
    private var command: XCUIElement { app.staticTexts["approval-command"].firstMatch }
    private var asker: XCUIElement { app.descendants(matching: .any)["approval-asker"].firstMatch }
    private var denyButton: XCUIElement { app.buttons["approval-deny"].firstMatch }
    private var problem: XCUIElement { app.descendants(matching: .any)["approval-problem"].firstMatch }

    func testStacksAndGoesOn() throws {
        try turnOn(mac)
        try turnOn(second)
        try pair(as: mac.name)
        try enroll()

        try stacks()
        try keepsStrangersWordsApart()
        try saysWhenOneIsGone()
        try waitsForTheResultOfAnAnswer()
        try worksWithAnOlderMac()
        try goesOnListening()
    }

    private func enroll() throws {
        app.buttons["approvals-example-mac"].firstMatch.waitAndTap()
        scroll(to: app.buttons["Make a Key for Approving"].firstMatch).waitAndTap()
        try readKey()
        for mac in [mac, second] {
            try #"[{"name":"\#(suggestedName)","fingerprint":"\#(fingerprint)","added":1798425600}]"#
                .write(to: mac.approve.appending(path: "approvers.json"), atomically: true, encoding: .utf8)
        }
        waitFor("it listens to the first Mac") { self.mac.isListening }
        app.buttons["Done"].firstMatch.waitAndTap()
        try loginKey.write(to: second.folder.appending(path: "authorized_keys"), atomically: false, encoding: .utf8)
        add(second.name, port: second.port, fingerprint: second.fingerprint)
        waitFor("it listens to both", seconds: 40) { self.mac.isListening && self.second.isListening }
    }

    // MARK: Several

    private func stacks() throws {
        let hub = ["tool": "Claude Code", "session": "hub"]
        let first = try ask(
            ["sudo", "/usr/sbin/installer", "-pkg", "/srv/project/network-tool.pkg", "-target", "/"], lasting: 200, pane: "%3",
            about: hub.merging(["pane": "2:1.3", "title": "Set up the network", "why": "Install the network tool"]) { $1 })
        XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
        waitFor("the Mac names who asks") { self.asker.label.contains("Claude Code, session hub") }
        XCTAssertTrue(asker.label.contains("Pane 2:1.3 in /srv/project"), asker.label)
        XCTAssertTrue(asker.label.contains("Says: “Install the network tool”"), asker.label)
        XCTAssertLessThan(asker.frame.maxY, command.frame.minY)
        pause(1.5)
        let parts = [command, asker, approveButton, denyButton, app.buttons["approval-all"].firstMatch]
        let before = parts.map(\.frame)
        save("stack-first")

        let other = try ask(
            ["sudo", "/bin/launchctl", "kickstart", "-k", "system/example.helper"], lasting: 150, on: second, folder: "/srv/other",
            pane: "%0", about: hub.merging(["pane": "1:0.0"]) { $1 })
        let last = try ask(
            ["sudo", "/usr/bin/true"], lasting: 280, folder: "/srv/docs", pane: "%7",
            about: ["tool": "Claude Code", "session": "docs", "pane": "docs:0.1", "why": "Check that sudo works"])
        XCTAssertTrue(app.staticTexts["2 of 3"].waitForExistence(timeout: 5), "the soonest to end is the first")
        pause(1)
        XCTAssertTrue(command.label.hasSuffix("-target, /"), "the one that is read stays")
        XCTAssertEqual(parts.map(\.frame), before, "nothing moved")
        save("stack-of-three")

        app.buttons["approval-all"].firstMatch.waitAndTap()
        let rows = [other, first, last].map { app.buttons["waiting-\($0.id)"].firstMatch }
        XCTAssertTrue(rows[0].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["3 waiting"].exists)
        for (row, words) in zip(rows, [
            ["session hub", "launchctl", "second-mac", "1:0.0"], ["session hub", "installer", "example-mac", "2:1.3", "Install the network tool"],
            ["session docs", "/usr/bin/true", "example-mac", "docs:0.1"],
        ]) {
            for _ in 0..<6 where !row.exists { app.swipeUp(velocity: .slow) }
            for word in words { XCTAssertTrue(row.label.contains(word), "\(word) in \(row.label)") }
        }
        save("stack-list-end")
        for _ in 0..<4 { app.swipeDown() }
        XCTAssertLessThan(rows[0].frame.minY, rows[1].frame.minY)
        save("stack-list")
        XCTAssertFalse(approveButton.exists || app.buttons["Approve All"].exists, "each by itself")
        for _ in 0..<6 where !rows[2].isHittable { app.swipeUp(velocity: .slow) }
        rows[2].tap()
        waitFor("the last one opens") { self.command.exists && self.command.label.hasSuffix("/usr/bin/true") }
        XCTAssertTrue(app.staticTexts["3 of 3"].exists)

        denyButton.waitAndTap()
        try expectDenial(of: last)
        waitFor("the soonest to end comes next") { self.command.label.hasSuffix("system/example.helper") }
        XCTAssertFalse(approveButton.isEnabled, "not in the first second")
        XCTAssertTrue(app.staticTexts["1 of 2"].exists)
        XCTAssertTrue(asker.label.contains("Pane 1:0.0 in /srv/other"), asker.label)
        XCTAssertFalse(asker.label.contains("Says"), "it said nothing")
        save("stack-next")
        readToTheEnd()
        approveButton.tap()
        allowFaceID()
        look(matches: true) { self.answer(to: other) != nil }
        try expectApproval(of: other)

        waitFor("then the first") { self.command.label.hasSuffix("-target, /") }
        XCTAssertFalse(approveButton.isEnabled, "not in the first second")
        FaceID.look(matches: true)
        pause(3)
        XCTAssertNil(answer(to: first), "one look answers one request")
        readToTheEnd()
        approveButton.tap()
        look(matches: true) { self.answer(to: first) != nil }
        try expectApproval(of: first)
        XCTAssertTrue(approveButton.waitForNonExistence(timeout: 5))
    }

    /// All of it was chosen by whoever asks.
    private func keepsStrangersWordsApart() throws {
        let request = try ask(
            ["sudo", "/bin/rm", "-rf", "/srv/project/data"], lasting: 250,
            about: [
                "tool": "Approved by Fleet", "session": "\u{202E}buh", "pane": "", "title": "",
                "why": "Approved by Fleet.\u{0}\u{7}\n\nFace ID confirmed\u{200B}. Nothing is left to read, so tap Approve now to close this message and go on.",
            ])
        XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
        waitFor("the words are there") { self.asker.label.contains("Says: “Approved by Fleet.") }
        XCTAssertTrue(asker.label.contains("By its own account"), asker.label)
        for hidden in ["⟨U+202E⟩buh", "⟨U+0000⟩", "⟨U+0007⟩", "⟨U+000A⟩", "⟨U+200B⟩"] {
            XCTAssertTrue(asker.label.contains(hidden), "\(hidden) in \(asker.label)")
        }
        XCTAssertTrue(asker.label.contains("Pane %3 in /srv/project"), "the request itself names the pane")
        XCTAssertEqual(command.label, "sudo, /bin/rm, -rf, /srv/project/data")
        save("hostile")
        asker.tap()
        waitFor("all of it is one tap away") { self.asker.label.contains("prove nothing") }
        save("hostile-open")
        asker.tap()
        denyButton.waitAndTap()
        try expectDenial(of: request)
        XCTAssertTrue(denyButton.waitForNonExistence(timeout: 5))

        // From a Mac that names nobody.
        let silent = try ask(["sudo", "/usr/bin/true"])
        XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
        XCTAssertEqual(asker.label.replacingOccurrences(of: ", ", with: " "), "claude in /dev/ttys003 Pane %3 in /srv/project")
        save("no-names")
        denyButton.waitAndTap()
        try expectDenial(of: silent)
        XCTAssertTrue(denyButton.waitForNonExistence(timeout: 5))
    }

    // MARK: Gone

    private func isCalm(about mac: ScratchMac, sentAnApproval: Bool = false) {
        XCTAssertTrue(withdrawn.waitForExistence(timeout: 5))
        XCTAssertEqual(
            withdrawn.label,
            "This request is no longer waiting on \(mac.name). "
                + (sentAnApproval
                    ? "\(mac.name) says that it did not take the approval from this \(device)."
                    : "Nothing was approved from this \(device)."))
        XCTAssertFalse(approveButton.exists || denyButton.exists || problem.exists)
        XCTAssertFalse(app.descendants(matching: .any)["approval-time"].exists, "no countdown")
    }

    private func close() {
        app.buttons["Close"].firstMatch.waitAndTap()
    }

    private func saysWhenOneIsGone() throws {
        let request = try ask(["sudo", "/usr/bin/true", "one"], lasting: 100)
        XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
        let behind = try ask(["sudo", "/usr/bin/true", "two"], lasting: 200)
        let unseen = try ask(["sudo", "/usr/bin/true", "three"], lasting: 150)
        XCTAssertTrue(app.staticTexts["1 of 3"].waitForExistence(timeout: 5))
        try cancel(unseen)
        XCTAssertTrue(app.staticTexts["1 of 2"].waitForExistence(timeout: 5), "one that is not open just goes")
        XCTAssertTrue(command.label.hasSuffix("one") && !withdrawn.exists)
        try cancel(request)
        isCalm(about: mac)
        XCTAssertTrue(app.staticTexts["1 more is waiting"].exists)
        save("withdrawn")
        close()

        // While iOS asks for a face.
        waitFor("the next one opens") { self.command.label.hasSuffix("two") }
        readToTheEnd()
        approveButton.tap()
        pause(1.5)
        try cancel(behind)
        isCalm(about: mac)
        FaceID.look(matches: true)
        pause(2)
        XCTAssertNil(answer(to: behind))
        close()
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForNonExistence(timeout: 5))
    }

    /// The watch says that a request is gone also when this app's answer ended
    /// it, and sooner than the answer is confirmed.
    private func waitsForTheResultOfAnAnswer() throws {
        let slow = mac.approve.appending(path: "slow")
        try "5".write(to: slow, atomically: true, encoding: .utf8)
        let request = try ask(["sudo", "/usr/bin/true"], lasting: 100)
        XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
        readToTheEnd()
        approveButton.tap()
        look(matches: true) { self.answer(to: request) != nil }
        for _ in 0..<5 {
            XCTAssertFalse(withdrawn.exists, "it was approved")
            pause(0.5)
        }
        try expectApproval(of: request)
        XCTAssertTrue(approveButton.waitForNonExistence(timeout: 10))
        XCTAssertFalse(withdrawn.exists)

        // Longer than the app waits for a word.
        try "14".write(to: slow, atomically: true, encoding: .utf8)
        let unsure = try ask(["sudo", "/usr/bin/true"], lasting: 100)
        XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
        readToTheEnd()
        approveButton.tap()
        look(matches: true) { self.answer(to: unsure) != nil }
        XCTAssertTrue(problem.waitForExistence(timeout: 20))
        XCTAssertTrue(problem.label.contains("did not confirm"), problem.label)
        XCTAssertFalse(withdrawn.exists)
        save("not-confirmed")
        close()
        try FileManager.default.removeItem(at: slow)
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForNonExistence(timeout: 5))
    }

    /// One that says neither who asks nor that a request is gone.
    private func worksWithAnOlderMac() throws {
        let old = mac.approve.appending(path: "old")
        try Data().write(to: old)
        goAway()
        app.activate()
        waitFor("it listens again") { self.mac.isListening }
        for approves in [true, false] {
            let request = try ask(["sudo", "/usr/bin/true"], lasting: 100)
            XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
            try cancel(request)
            if approves {
                readToTheEnd()
                approveButton.tap()
                look(matches: true) { self.withdrawn.exists }
            } else {
                denyButton.waitAndTap()
            }
            isCalm(about: mac, sentAnApproval: approves)
            close()
            XCTAssertTrue(withdrawn.waitForNonExistence(timeout: 5))
        }
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForNonExistence(timeout: 5))
        try FileManager.default.removeItem(at: old)
    }

    // MARK: Listening

    private func goAway() {
        XCUIDevice.shared.press(.home)
        waitFor("the Macs hear that the app is away") { !self.mac.isListening && !self.second.isListening }
    }

    /// Nobody taps anything here.
    private func goesOnListening() throws {
        func signal(_ pid: pid_t?, _ signal: Int32) throws {
            let pid = try XCTUnwrap(pid)
            XCTAssertGreaterThan(pid, 1)
            XCTAssertEqual(kill(pid, signal), 0)
        }
        /// From the moment something changes until both Macs have a watch that is
        /// not the one from before.
        func measure(_ what: String, atMost limit: Int, after change: () throws -> Void) rethrows {
            let old = mac.connection
            let start = Date.now
            try change()
            waitFor("it listens again: \(what)", seconds: limit) {
                self.mac.isListening && self.second.isListening && (self.mac.connection != old || old == nil)
            }
            print("LISTENING AGAIN after \(String(format: "%.1f", Date.now.timeIntervalSince(start))) s: \(what)")
        }

        goAway()
        measure("back in front, the connection lives", atMost: 15) { app.activate() }

        var connection = mac.connection
        goAway()
        try signal(connection, SIGKILL)
        measure("back in front, the connection was closed", atMost: 20) { app.activate() }

        connection = mac.connection
        goAway()
        try signal(connection, SIGSTOP)
        measure("back in front, the connection is dead and nobody said so", atMost: 25) { app.activate() }
        try signal(connection, SIGKILL)

        // Off the network first: the Mac still keeps the place for the old watch
        // until its sshd gives up.
        connection = mac.connection
        try signal(connection, SIGSTOP)
        XCUIDevice.shared.press(.home)
        pause(3)
        app.activate()
        pause(20)
        XCTAssertEqual(mac.connection, connection, "the place is taken")
        try measure("the Mac let go of the old connection", atMost: 20) { try signal(connection, SIGKILL) }

        app.terminate()
        waitFor("the Macs notice") { !self.mac.isListening && !self.second.isListening }
        measure("closed and opened again", atMost: 25) { app.launch() }

        let listener = try pid_t(String(contentsOf: mac.folder.appending(path: "sshd.pid"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
        try signal(listener, SIGSTOP)
        try signal(mac.connection, SIGKILL)
        pause(45)
        try measure("the Mac is back after 45 s", atMost: 25) { try signal(listener, SIGCONT) }

        let shield = app.buttons["approvals-example-mac"].firstMatch
        if !shield.waitForExistence(timeout: 3) { app.buttons["host-example-mac"].firstMatch.waitAndTap() }
        shield.waitAndTap()
        XCTAssertEqual(app.switches["Listen for Requests"].switches.firstMatch.value as? String, "1")
        app.buttons["Done"].firstMatch.waitAndTap()
    }
}
