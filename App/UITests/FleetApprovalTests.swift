import XCTest

/// Approving `sudo` with fleet's own code on the other side: its `phone-access`
/// over ssh, and its PAM module in the helper that fleet tests it with. That
/// module writes each request and judges each answer here; this test only reads
/// its verdict. scripts/fleet-mac is what it talks to.
@MainActor
final class FleetApprovalTests: ApprovalTestCase {
    private var calls = 0

    func testAgainstFleetsOwnCode() throws {
        try pair(as: "testhost")
        let button = app.buttons["approvals-testhost"].firstMatch
        pause(3)
        XCTAssertFalse(button.exists, "turned off there, and it never asked this device")
        try mac("turn", ["on": true])
        leaveAndReturn()
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        button.waitAndTap()
        try enroll()
        app.buttons["Done"].firstMatch.waitAndTap()

        try approves()
        try denies()
        try namesTheSession()
        try expires()
        try answersTwoInTurn()
        try showsWhatWasCut()
        try showsTheEnvironment()
        try signsOnlyWhatItShows()
        try isToldWhenSudoGaveUp()
        try losesTheConnection()
        try losesTheNetwork()
        try saysWhyItDoesNotListen(button)
        XCTAssertEqual(try mac("left")["files"] as? [String], [], "no request and no answer is left on the Mac")
    }

    // MARK: Cases

    /// With the real `approver add`, which takes the line and the characters from
    /// this screen.
    private func enroll() throws {
        waitFor("a key is asked for") { self.app.buttons["Make a Key for Approving"].exists }
        app.buttons["Make a Key for Approving"].waitAndTap()
        waitFor("the Mac does not know the key (5)", seconds: 40) { self.refusal.label.contains("does not have this device's key") }
        let line = scroll(to: app.staticTexts["approval-key"]).label
        let typed = scroll(to: app.descendants(matching: .any)["approval-typed"].firstMatch).label.replacingOccurrences(of: " ", with: "")
        let command = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'fleet-approver add'")).firstMatch.label
        let words = command.split(separator: " ").map(String.init)
        XCTAssertEqual(command, "/usr/bin/sudo /run/current-system/sw/bin/fleet-approver add \(suggestedName) --clipboard")

        let wrong = try mac("enroll", ["name": words[3], "line": line, "typed": "AAAAAAAAAAAA"])
        XCTAssertNotEqual(wrong["status"] as? Int, 0)
        let done = try mac("enroll", ["name": words[3], "line": line, "typed": typed])
        XCTAssertEqual(done["status"] as? Int, 0, "\(done)")
        listens()
        XCTAssertTrue(scroll(to: app.descendants(matching: .any)["approver-\(words[3])"].firstMatch).label.contains("This device"))
        approver = (words[3], line, typed)
    }
    private var approver = (name: "", line: "", typed: "")

    private func approves() throws {
        let id = try ask(["-getremotelogin"])
        XCTAssertTrue(app.staticTexts["approval-command"].label.hasSuffix("-getremotelogin"))
        XCTAssertTrue(app.staticTexts["Run this as root?"].exists)
        try approve(id)
        try expect("approved", of: id)
        // The same answer, judged again by the module: for the bytes that it
        // wrote, and for each of them with one bit changed.
        let verdict = try mac("judge", ["id": id])
        XCTAssertEqual(verdict["same"] as? String, "approved")
        XCTAssertEqual(verdict["changed"] as? [String], ["bad-signature"])
        XCTAssertGreaterThan(verdict["count"] as? Int ?? 0, 300)
    }

    private func denies() throws {
        let id = try ask(["deny"])
        app.buttons["approval-deny"].waitAndTap()
        try expect("denied", of: id)
    }

    private func namesTheSession() throws {
        let id = try ask(["named"], seconds: 120, session: "hub")
        let asker = app.descendants(matching: .any)["approval-asker"].firstMatch
        waitFor("fleet found the session") { asker.label.contains("Claude Code, session hub") }
        XCTAssertTrue(asker.label.contains("Pane %3 in /"), asker.label)
        save("fleet-session")
        try approve(id)
        try expect("approved", of: id)
    }

    private func expires() throws {
        let id = try ask(["late"], seconds: 5)
        XCTAssertTrue(app.descendants(matching: .any)["approval-expired"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(approveButton.exists)
        try expect("expired", of: id, closing: true)
    }

    private func answersTwoInTurn() throws {
        let first = try ask(["one"])
        let second = try ask(["two"], isShown: false)
        XCTAssertTrue(app.staticTexts["1 of 2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["approval-command"].label.hasSuffix("one"))
        try approve(first)
        XCTAssertEqual(try verdict(on: first), "approved")
        XCTAssertNil(try mac("result", ["id": second])["result"], "the other still waits")
        waitFor("the next one is shown") { self.app.staticTexts["approval-command"].label.hasSuffix("two") }
        app.buttons["approval-deny"].waitAndTap()
        try expect("denied", of: second)
    }

    private func showsWhatWasCut() throws {
        let long = (1...60).map { "--exclude=/srv/project/\(String(repeating: "x", count: 70))/\($0)" }
        let id = try ask(["a b", "x\u{202E}cod.exe", "p\u{430}th", "tab\there", ""] + long, seconds: 120)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Not all of it is shown'")).firstMatch.exists)
        let command = app.staticTexts["approval-command"].label
        XCTAssertTrue(command.contains("x⟨U+202E⟩cod.exe") && command.contains("--exclude=/srv/project/"), command)
        XCTAssertFalse(command.contains("/60"), "the Mac cut the end")
        save("fleet-cut")
        try approve(id)
        try expect("approved", of: id)
    }

    private func showsTheEnvironment() throws {
        let id = try ask(
            ["visudo"], environment: ["EDITOR": "vim -u NONE", "SUDO_EDITOR": "", "HOME": "/tmp/elsewhere", "PATH": "/tmp/bin:/usr/bin", "SECRET": "not for the phone"],
            seconds: 120)
        readToTheEnd()
        for text in ["vim -u NONE", "/tmp/elsewhere", "/tmp/bin:/usr/bin", "HOME and EDITOR"] {
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists, text)
        }
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'not for the phone'")).firstMatch.exists)
        save("fleet-environment")
        try approve(id)
        try expect("approved", of: id)
    }

    /// A program of the same user can rewrite the file that the app reads. The app
    /// signs what it was shown, and the module compares with what it wrote.
    private func signsOnlyWhatItShows() throws {
        let id = try ask(["harmless"], change: ["harmless", "HARMLESS"])
        XCTAssertTrue(app.staticTexts["approval-command"].label.hasSuffix("HARMLESS"))
        try approve(id)
        try expect("bad-signature", of: id)
    }

    /// Ctrl+C at the Mac.
    private func isToldWhenSudoGaveUp() throws {
        let id = try ask(["gone"])
        try mac("interrupt", ["id": id])
        XCTAssertEqual(try verdict(on: id), "interrupted")
        XCTAssertTrue(withdrawn.waitForExistence(timeout: 5))
        XCTAssertEqual(withdrawn.label, "This request is no longer waiting on testhost. Nothing was approved from this \(device).")
        XCTAssertFalse(approveButton.exists || app.buttons["approval-deny"].exists)
        save("fleet-gone")
        close()
    }

    private func losesTheConnection() throws {
        let id = try ask(["dropped"])
        try mac("drop", ["how": "kill"])
        XCTAssertEqual(try verdict(on: id), "listener-gone", "sudo goes on to its next way of asking")
        save("fleet-dropped")
        listens()
        readToTheEnd()
        approveButton.tap()
        // The new watch never heard of it, so only the answer tells.
        look(matches: true) { self.withdrawn.exists }
        XCTAssertTrue(withdrawn.label.contains("says that it did not take the approval"), withdrawn.label)
        close()
        let next = try ask(["after"])
        try approve(next)
        try expect("approved", of: next)
    }

    /// The connection looks open and carries nothing.
    private func losesTheNetwork() throws {
        let id = try ask(["silent"])
        readToTheEnd()
        try mac("drop", ["how": "stop"])
        approveButton.tap()
        look(matches: true) { self.app.staticTexts["Sending"].exists || self.problem.exists }
        waitFor("it says that it cannot know", seconds: 30) { self.problem.exists }
        XCTAssertTrue(problem.label.contains("did not confirm"), problem.label)
        save("fleet-silent")
        try mac("drop", ["how": "go on"])
        XCTAssertTrue(["approved", "listener-gone"].contains(try verdict(on: id)), "as the words say, either can be")
        close()
        listens()
    }

    private func saysWhyItDoesNotListen(_ button: XCUIElement) throws {
        button.waitAndTap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
        try mac("turn", ["on": false])
        leaveAndReturn()
        waitFor("3", seconds: 40) { self.refusal.exists && self.refusal.label.contains("not turned on for this Mac") }
        try mac("turn", ["on": true])

        XCUIDevice.shared.press(.home)
        waitFor("the place is free") { !self.isListening }
        let heard = try mac("other", ["listens": true])
        XCTAssertTrue((heard["text"] as? String)?.contains("heartbeat") == true, "\(heard)")
        app.activate()
        waitFor("4", seconds: 40) { self.refusal.exists && self.refusal.label.contains("Another device, or a program on the Mac, is listening") }
        try mac("other", ["listens": false])
        listens()

        XCTAssertEqual(try mac("remove", ["name": approver.name])["status"] as? Int, 0)
        waitFor("5", seconds: 40) { self.refusal.exists && self.refusal.label.contains("now says that it does not") }
        XCTAssertFalse(isListening)
        let again = try mac("enroll", ["name": approver.name, "line": approver.line, "typed": approver.typed])
        XCTAssertEqual(again["status"] as? Int, 0, "\(again)")
        listens()
        app.buttons["Done"].firstMatch.waitAndTap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForNonExistence(timeout: 5))
    }

    // MARK: The Mac

    private var refusal: XCUIElement { app.descendants(matching: .any)["approval-refused-watch"].firstMatch }
    private var problem: XCUIElement { app.descendants(matching: .any)["approval-problem"].firstMatch }

    @discardableResult
    private func mac(_ verb: String, _ call: [String: Any] = [:]) throws -> [String: Any] {
        let path = scratch.appending(path: "calls/\(calls)")
        calls += 1
        try JSONSerialization.data(withJSONObject: call.merging(["do": verb]) { $1 })
            .write(to: path.appendingPathExtension("json"), options: .atomic)
        let done = path.appendingPathExtension("done")
        for _ in 0..<900 {
            if FileManager.default.fileExists(atPath: done.path) { break }
            pause(0.05)
        }
        let answer = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: done)) as? [String: Any])
        XCTAssertNil(answer["error"], "\(verb) \(call)")
        return answer
    }

    /// As fleet's own `approvals listening` tells it.
    private var isListening: Bool { (try? mac("listening")["status"] as? Int) == 0 }

    private func listens() { waitFor("the Mac has this phone as a listener", seconds: 60) { self.isListening } }

    private func ask(
        _ words: [String], environment: [String: String]? = nil, seconds: Int = 60, change: [String]? = nil, session: String? = nil,
        isShown: Bool = true
    ) throws -> String {
        var call: [String: Any] = ["words": words, "seconds": seconds]
        call["environment"] = environment
        call["change"] = change
        call["session"] = session
        let id = try XCTUnwrap(mac("ask", call)["id"] as? String)
        if isShown { XCTAssertTrue(app.buttons["approval-deny"].waitForExistence(timeout: 8)) }
        return id
    }

    private func approve(_ id: String) throws {
        readToTheEnd()
        approveButton.tap()
        allowFaceID()
        look(matches: true) { (try? self.mac("result", ["id": id])["result"]) != nil }
    }

    private func verdict(on id: String) throws -> String? {
        waitFor("sudo hears of it", seconds: 70) { (try? self.mac("result", ["id": id])["result"]) != nil }
        return try mac("result", ["id": id])["result"] as? String
    }

    private func expect(_ result: String, of id: String, closing: Bool = false) throws {
        XCTAssertEqual(try verdict(on: id), result)
        if closing { close() }
        XCTAssertTrue(app.buttons["approval-deny"].waitForNonExistence(timeout: 8))
    }

    private func close() {
        app.buttons["Close"].firstMatch.waitAndTap()
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForNonExistence(timeout: 5))
    }
}
