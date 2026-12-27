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

        app.buttons["This Device's Key"].firstMatch.tap()
        let key = app.staticTexts["public-key"]
        XCTAssertTrue(key.waitForExistence(timeout: 10))
        try (key.label + "\n").write(to: scratch.appending(path: "authorized_keys"), atomically: false, encoding: .utf8)
        app.buttons["Done"].tap()

        app.buttons["Add a Mac"].firstMatch.tap()
        fill("Address", "127.0.0.1")
        fill("User", values["SCRATCH_USER"]!)
        fill("Port", values["SCRATCH_PORT"]!, replacing: true)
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

        let escape = app.buttons["key-Escape"]
        XCTAssertTrue(escape.waitForExistence(timeout: 10))
        waitUntilEnabled(escape)
        pause(1)
        save("terminal")

        showKeyboard()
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
    }

    private func showKeyboard() {
        app.navigationBars.buttons["Keyboard"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
    }

    private func fill(_ field: String, _ text: String, replacing: Bool = false) {
        let element = app.textFields["field-\(field)"]
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        element.tap()
        if replacing {
            // The cursor lands wherever the tap was; go to the end first.
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
            element.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6))
        }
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
