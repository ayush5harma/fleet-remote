import CryptoKit
import XCTest
import notify

/// Approving `sudo`, against the scratch host that scripts/approval-test.sh
/// starts. The host's `phone-access` is a stand-in and so is its sudo: a request
/// is a file that this test writes, and the answer one that it reads and checks
/// as the Mac's module would.
@MainActor
final class ApprovalTests: XCTestCase {
    private var app: XCUIApplication!
    private var values: [String: String] = [:]
    private var approve: URL!
    private var publicKey: P256.Signing.PublicKey!
    private var fingerprint = ""

    override func setUp() async throws {
        continueAfterFailure = false
        values = ProcessInfo.processInfo.environment
        try XCTSkipIf(values["APPROVALS"] == nil, "run scripts/approval-test.sh")
        approve = URL(filePath: values["SCRATCH_DIR"]!).appending(path: "approve")
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        FaceID.enroll()
        app = XCUIApplication()
        if let size = values["TEXT_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()
    }

    func testAsksAndAnswers() throws {
        try pair()
        let button = app.buttons["approvals-example-mac"].firstMatch
        pause(3)
        XCTAssertFalse(button.exists, "a host without the feature shows nothing")

        // The same host, once its owner has turned the feature on.
        for folder in ["requests", "responses"] {
            try FileManager.default.createDirectory(at: approve.appending(path: folder), withIntermediateDirectories: true)
        }
        leaveAndReturn()
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        XCTAssertFalse(isListening, "it does not listen before the Mac has its key")
        try enroll(through: button)

        try approvesAPlainOne()
        try showsAllOfADifficultOne()
        try takesThemInTurn()
        try comesUpOverAnotherSheet()
        try refusesOneOfAnotherMac()
        try saysThatOneExpired()
        try takesTheQuestionBack()
        try saysThatAFileIsEdited()
        try saysWhyItDoesNotListen()

        XCUIDevice.shared.press(.home)
        waitFor("the Mac hears that the app is away") { !self.isListening }
        app.activate()
        waitFor("it listens again") { self.isListening }

        button.tap()
        app.switches["Listen for Requests"].switches.firstMatch.tap()
        waitFor("it stops when it is turned off") { !self.isListening }
        waitFor("the page says so") { self.app.staticTexts["approval-state"].label.hasSuffix("Off") }
        app.buttons["Done"].firstMatch.waitAndTap()
        let ignored = try ask(["sudo", "/usr/bin/true"])
        pause(3)
        XCTAssertFalse(approveButton.exists)
        XCTAssertNil(answer(to: ignored))
    }

    // MARK: Setting up

    private func pair() throws {
        app.buttons["This Device's Key"].firstMatch.waitAndTap()
        let key = app.staticTexts["public-key"]
        XCTAssertTrue(key.waitForExistence(timeout: 10))
        try (key.label + "\n").write(
            to: URL(filePath: values["SCRATCH_DIR"]!).appending(path: "authorized_keys"), atomically: false, encoding: .utf8)
        app.buttons["Done"].firstMatch.waitAndTap()

        var link = URLComponents(string: "fleet-remote://pair")!
        link.queryItems = [
            "host": "example-mac", "user": values["SCRATCH_USER"]!, "port": values["SCRATCH_PORT"]!,
            "other.address": "127.0.0.1", "hostkey": values["SCRATCH_FINGERPRINT"]!,
        ].map { URLQueryItem(name: $0.key, value: $0.value) }
        XCUIDevice.shared.system.open(link.url!)
        let open = springboard.buttons["Open"]
        if open.waitForExistence(timeout: 5) { open.tap() }
        app.buttons["Add"].firstMatch.waitAndTap()
        let anyway = app.alerts.buttons["Add Anyway"]
        if anyway.waitForExistence(timeout: 2) { anyway.tap() }
        XCTAssertTrue(app.descendants(matching: .any)["pane-Approve the release plan?"].firstMatch.waitForExistence(timeout: 20))
    }

    private func enroll(through button: XCUIElement) throws {
        button.waitAndTap()
        app.buttons["Make a Key for Approving"].waitAndTap()
        let line = scroll(to: app.staticTexts["approval-key"])
        let fields = line.label.split(separator: " ")
        XCTAssertEqual(fields.first, "ecdsa-sha2-nistp256")
        let wire = try XCTUnwrap(Data(base64Encoded: String(fields[1])))
        publicKey = try P256.Signing.PublicKey(x963Representation: wire.suffix(65))
        fingerprint = "SHA256:" + Data(SHA256.hash(data: wire)).base64EncodedString().replacingOccurrences(of: "=", with: "")
        save("enroll")
        XCTAssertEqual(
            scroll(to: app.descendants(matching: .any)["approval-typed"].firstMatch).label.replacingOccurrences(of: " ", with: ""),
            String(fingerprint.suffix(12)))
        save("enroll-typed")

        let other = "SHA256:" + String(repeating: "B", count: 42) + "A"
        try #"""
            [{"name":"my-phone","fingerprint":"\#(fingerprint)","added":1798425600},{"name":"old-tablet","fingerprint":"\#(other)","added":1790000000}]
            """#.write(to: approve.appending(path: "approvers.json"), atomically: true, encoding: .utf8)
        waitFor("the page notices the key and the app listens") { self.isListening }
        let stranger = scroll(to: app.descendants(matching: .any)["approver-old-tablet"].firstMatch)
        XCTAssertTrue(stranger.label.contains("Not this device"))
        XCTAssertTrue(app.descendants(matching: .any)["approver-my-phone"].firstMatch.label.contains("This device"))
        save("approvers")
        app.buttons["Done"].firstMatch.waitAndTap()
    }

    // MARK: Requests

    private func approvesAPlainOne() throws {
        let request = try ask(["sudo", "/usr/bin/systemsetup", "-getremotelogin"], environment: [])
        XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["approval-command"].label, "sudo, /usr/bin/systemsetup, -getremotelogin")
        XCTAssertTrue(app.staticTexts["Run this as root?"].exists)
        readToTheEnd()
        save("request")
        approveButton.tap()
        allowFaceID()
        look(matches: true) { self.answer(to: request) != nil }
        try expectApproval(of: request)
        XCTAssertTrue(approveButton.waitForNonExistence(timeout: 5))
    }

    private func showsAllOfADifficultOne() throws {
        let long = (1...40).map { "--exclude=/srv/project/build/cache/\($0)" }
        let request = try ask(
            ["sudo", "-HE", "rsync", "-a", "a b", "x\u{202E}cod.exe", "p\u{430}th", ""] + long + ["/srv/project", "/mnt/backup"],
            environment: [("EDITOR", "vim -u NONE"), ("PATH", "/tmp/bin:/usr/bin:/bin")], truncated: true)
        XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
        pause(2)
        XCTAssertFalse(approveButton.isEnabled, "the end has not been seen")
        XCTAssertTrue(app.staticTexts["approval-command"].label.contains("x⟨U+202E⟩cod.exe"))
        for title in ["Not all of it is shown", "Passes on variables you cannot see", "Has characters that hide", "Has unusual characters"] {
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.exists, title)
        }
        save("difficult")
        readToTheEnd()
        save("difficult-end")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'PATH decides which file'")).firstMatch.exists)

        // Somebody else's face, and then the user's own mind.
        approveButton.tap()
        let cancel = springboard.buttons["Cancel"].firstMatch
        look(matches: false) { cancel.exists }
        cancel.tap()
        let problem = app.descendants(matching: .any)["approval-problem"].firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 10))
        XCTAssertNil(answer(to: request))
        save("not-approved")
        app.buttons["approval-deny"].waitAndTap()
        XCTAssertEqual(try waitForAnswer(to: request)["decision"] as? String, "deny")
        XCTAssertTrue(approveButton.waitForNonExistence(timeout: 5))
    }

    private func takesThemInTurn() throws {
        let first = try ask(["sudo", "/bin/echo", "one"])
        XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
        let second = try ask(["sudo", "/bin/echo", "two"])
        XCTAssertTrue(app.staticTexts["1 more is waiting"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["approval-command"].label.hasSuffix("one"))
        save("queue")
        app.buttons["approval-deny"].waitAndTap()
        XCTAssertEqual(try waitForAnswer(to: first)["decision"] as? String, "deny")
        XCTAssertNil(answer(to: second))
        waitFor("the next one is shown") { self.app.staticTexts["approval-command"].label.hasSuffix("two") }
        XCTAssertFalse(approveButton.isEnabled, "not in the first second")
        readToTheEnd()
        approveButton.tap()
        look(matches: true) { self.answer(to: second) != nil }
        try expectApproval(of: second)
        XCTAssertTrue(approveButton.waitForNonExistence(timeout: 5))
    }

    private func comesUpOverAnotherSheet() throws {
        app.buttons["approvals-example-mac"].firstMatch.waitAndTap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
        let request = try ask(["sudo", "/usr/bin/true"])
        XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["approval-deny"].isHittable)
        app.buttons["approval-deny"].waitAndTap()
        XCTAssertEqual(try waitForAnswer(to: request)["decision"] as? String, "deny")
        XCTAssertTrue(approveButton.waitForNonExistence(timeout: 5))
        app.buttons["Done"].firstMatch.waitAndTap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForNonExistence(timeout: 5), "the sheet below works again")
    }

    private func refusesOneOfAnotherMac() throws {
        let request = try ask(["sudo", "/usr/bin/true"], host: "other-mac")
        let refusal = app.staticTexts["approval-refusal"]
        XCTAssertTrue(refusal.waitForExistence(timeout: 5))
        XCTAssertTrue(refusal.label.contains("other-mac"))
        XCTAssertFalse(approveButton.exists)
        save("refused")
        app.buttons["approval-deny"].waitAndTap()
        XCTAssertEqual(try waitForAnswer(to: request)["decision"] as? String, "deny")
        XCTAssertTrue(refusal.waitForNonExistence(timeout: 5))
    }

    /// The question for a face goes away with the request it is about.
    private func takesTheQuestionBack() throws {
        let request = try ask(["sudo", "/usr/bin/true"], lasting: 20)
        XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
        readToTheEnd()
        approveButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)["approval-expired"].firstMatch.waitForExistence(timeout: 30))
        FaceID.look(matches: true)
        pause(2)
        XCTAssertNil(answer(to: request))
        app.buttons["Close"].waitAndTap()
        XCTAssertTrue(app.buttons["Close"].waitForNonExistence(timeout: 5))
        try FileManager.default.removeItem(at: approve.appending(path: "requests/\(request.id).req"))
    }

    private func saysThatAFileIsEdited() throws {
        let request = try ask(["sudo", "-e", "/etc/hosts"], environment: [("EDITOR", "vim"), ("PATH", "/usr/bin:/bin")])
        XCTAssertTrue(approveButton.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Edit this file as root?"].exists)
        XCTAssertFalse(app.staticTexts["Run this as root?"].exists)
        save("edit")
        app.buttons["approval-deny"].waitAndTap()
        XCTAssertEqual(try waitForAnswer(to: request)["decision"] as? String, "deny")
        XCTAssertTrue(approveButton.waitForNonExistence(timeout: 5))
    }

    /// Turned off at the Mac, another device in its one place, the key gone.
    private func saysWhyItDoesNotListen() throws {
        let reason = app.descendants(matching: .any)["approval-refused-watch"].firstMatch
        func says(_ words: String...) {
            waitFor(words[0], seconds: 40) { reason.exists && words.allSatisfy(reason.label.contains) }
        }
        app.buttons["approvals-example-mac"].firstMatch.waitAndTap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(reason.exists)

        let off = approve.appending(path: "off")
        try Data().write(to: off)
        leaveAndReturn()
        says("not turned on for this Mac", "nix-switch")
        save("turned-off")
        try FileManager.default.removeItem(at: off)

        XCUIDevice.shared.press(.home)
        waitFor("the place is free") { !self.isListening }
        let other = open(approve.appending(path: "lock").path, O_RDWR)
        XCTAssertEqual(flock(other, LOCK_EX | LOCK_NB), 0)
        app.activate()
        says("Another device is listening", "Close Fleet Remote on the other device")
        save("elsewhere")
        close(other)
        waitFor("it takes over by itself", seconds: 40) { self.isListening }
        XCTAssertTrue(reason.waitForNonExistence(timeout: 5))

        let list = approve.appending(path: "approvers.json")
        let approvers = try Data(contentsOf: list)
        try Data("[]".utf8).write(to: list, options: .atomic)
        says("does not have this device's key", "Enroll it at the Mac")
        XCTAssertFalse(isListening)
        save("not-enrolled")
        try approvers.write(to: list, options: .atomic)
        waitFor("it notices that the key is back") { self.isListening }
        app.buttons["Done"].firstMatch.waitAndTap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForNonExistence(timeout: 5))
    }

    private func saysThatOneExpired() throws {
        let request = try ask(["sudo", "/usr/bin/true"], lasting: 5)
        XCTAssertTrue(approveButton.waitForExistence(timeout: 4))
        XCTAssertTrue(app.descendants(matching: .any)["approval-expired"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(approveButton.exists)
        save("expired")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Close"].waitForNonExistence(timeout: 5))
        XCTAssertNil(answer(to: request))
        try FileManager.default.removeItem(at: approve.appending(path: "requests/\(request.id).req"))
    }

    // MARK: The other side

    private struct Asked {
        let id: String
        let bytes: Data
    }

    private var isListening: Bool { FileManager.default.fileExists(atPath: approve.appending(path: "listening").path) }

    /// A waiting sudo, spelled as the Mac's module spells one.
    private func ask(
        _ arguments: [String], environment: [(String, String)] = [("PATH", "/usr/bin:/bin")], truncated: Bool = false,
        host: String = "example-mac", lasting: Int = 60
    ) throws -> Asked {
        func text(_ value: String) -> String {
            var out = "\""
            for scalar in value.unicodeScalars {
                switch scalar {
                case "\"", "\\": out += "\\\(scalar)"
                case "\u{202E}", "\u{0}"..."\u{1F}": out += String(format: "\\u%04x", scalar.value)
                default: out.unicodeScalars.append(scalar)
                }
            }
            return out + "\""
        }
        func hex(_ count: Int) -> String { (0..<count).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
        let id = hex(16)
        let now = Int(Date.now.timeIntervalSince1970)
        let line =
            #"{"v":1,"id":"\#(id)","nonce":"\#(hex(32))","created":\#(now),"expires":\#(now + lasting),"host":\#(text(host)),"user":"dev","uid":501,"service":"sudo","tty":"/dev/ttys003","cwd":"/srv/project","argv":["#
            + arguments.map(text).joined(separator: ",") + #"],"env":{"#
            + environment.map { "\(text($0.0)):\(text($0.1))" }.joined(separator: ",") + "},"
            + (truncated ? #""truncated":true,"# : "") + #""pane":"%3","parent":"claude"}"# + "\n"
        let file = approve.appending(path: "requests/\(id).req")
        try line.write(to: file.appendingPathExtension("tmp"), atomically: true, encoding: .utf8)
        try FileManager.default.moveItem(at: file.appendingPathExtension("tmp"), to: file)
        return Asked(id: id, bytes: Data(line.utf8))
    }

    private func answer(to request: Asked) -> [String: Any]? {
        guard let data = try? Data(contentsOf: approve.appending(path: "responses/\(request.id).rsp")) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func waitForAnswer(to request: Asked) throws -> [String: Any] {
        waitFor("an answer") { self.answer(to: request) != nil }
        return try XCTUnwrap(answer(to: request))
    }

    private func expectApproval(of request: Asked) throws {
        let answer = try waitForAnswer(to: request)
        XCTAssertEqual(answer["decision"] as? String, "approve")
        XCTAssertEqual(answer["key"] as? String, fingerprint)
        let hash = SHA256.hash(data: request.bytes).map { String(format: "%02x", $0) }.joined()
        let der = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(answer["sig"] as? String)))
        XCTAssertTrue(
            publicKey.isValidSignature(
                try P256.Signing.ECDSASignature(derRepresentation: der),
                for: Data("fleet-approve-v1\n\(request.id)\n\(hash)\napprove\n".utf8)))
    }

    // MARK: Driving

    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    private var approveButton: XCUIElement { app.buttons["approval-approve"].firstMatch }

    /// iOS asks once whether the app may use Face ID at all.
    private func allowFaceID() {
        for name in ["OK", "Allow"] where springboard.alerts.buttons[name].waitForExistence(timeout: 2) {
            springboard.alerts.buttons[name].tap()
            return
        }
    }

    /// A look from before iOS asks is lost, and when it asks depends on how busy
    /// the machine is.
    private func look(matches: Bool, until done: () -> Bool) {
        for _ in 0..<12 where !done() {
            FaceID.look(matches: matches)
            pause(1.5)
        }
    }

    private func readToTheEnd() {
        let scrolls = app.scrollViews.containing(.staticText, identifier: "approval-command").firstMatch
        for _ in 0..<40 where !approveButton.isEnabled { scrolls.swipeUp() }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: approveButton)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
    }

    @discardableResult
    private func scroll(to element: XCUIElement) -> XCUIElement {
        _ = element.waitForExistence(timeout: 3)
        let list = app.collectionViews["approvals-page"]
        for _ in 0..<15 where !element.exists || !element.isHittable { list.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists)
        return element
    }

    private func leaveAndReturn() {
        XCUIDevice.shared.press(.home)
        pause(2)
        app.activate()
    }

    private func waitFor(_ what: String, seconds: Int = 20, _ condition: () -> Bool) {
        for _ in 0..<(seconds * 4) where !condition() { pause(0.25) }
        XCTAssertTrue(condition(), what)
    }

    private func pause(_ seconds: TimeInterval) { _ = XCTWaiter.wait(for: [expectation(description: "")], timeout: seconds) }

    private func save(_ name: String) {
        guard let folder = values["SHOTS_DIR"] else { return }
        pause(0.7)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(filePath: folder).appending(path: "approval-\(name).png"))
    }
}

extension XCUIElement {
    @MainActor fileprivate func waitAndTap() {
        // One that exists can still be where nothing can hit it, as after a
        // turn of the device.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: self)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed, "\(self) can be tapped")
        tap()
    }
}

/// The simulator's Face ID, as its Features menu drives it.
private enum FaceID {
    static func enroll() {
        let name = "com.apple.BiometricKit.enrollmentChanged"
        var token: Int32 = 0
        guard notify_register_check(name, &token) == NOTIFY_STATUS_OK else { return }
        notify_set_state(token, 1)
        notify_post(name)
        notify_cancel(token)
    }

    static func look(matches: Bool) { notify_post("com.apple.BiometricKit_Sim.pearl.\(matches ? "match" : "nomatch")") }
}
