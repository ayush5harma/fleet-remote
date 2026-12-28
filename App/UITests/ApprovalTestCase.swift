import XCTest
import notify

/// What the tests of approving share: pairing with the scratch host that
/// scripts/approval-test.sh starts, Face ID and the way around the app.
@MainActor
class ApprovalTestCase: XCTestCase {
    var app: XCUIApplication!
    var values: [String: String] = [:]
    /// What a host needs to let the app in.
    private(set) var loginKey = ""
    var scratch: URL { URL(filePath: values["SCRATCH_DIR"]!) }

    override func setUp() async throws {
        continueAfterFailure = false
        values = ProcessInfo.processInfo.environment
        try XCTSkipIf(values["APPROVALS"] != "\(Self.self)", "run scripts/approval-test.sh")
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        FaceID.enroll()
        app = XCUIApplication()
        if let size = values["TEXT_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()
    }

    func pair(as name: String) throws {
        app.buttons["main-more"].firstMatch.waitAndTap()
        app.buttons["This Device's Key"].firstMatch.waitAndTap()
        let key = app.staticTexts["public-key"]
        XCTAssertTrue(key.waitForExistence(timeout: 10))
        loginKey = key.label + "\n"
        try loginKey.write(to: scratch.appending(path: "authorized_keys"), atomically: false, encoding: .utf8)
        app.buttons["Done"].firstMatch.waitAndTap()

        add(name, port: values["SCRATCH_PORT"]!, fingerprint: values["SCRATCH_FINGERPRINT"]!)
        XCTAssertTrue(app.descendants(matching: .any)["pane-Approve the release plan?"].firstMatch.waitForExistence(timeout: 20))
    }

    func add(_ name: String, port: String, fingerprint: String) {
        var link = URLComponents(string: "fleet-remote://pair")!
        link.queryItems = [
            "host": name, "user": values["SCRATCH_USER"]!, "port": port, "other.address": "127.0.0.1", "hostkey": fingerprint,
        ].map { URLQueryItem(name: $0.key, value: $0.value) }
        XCUIDevice.shared.system.open(link.url!)
        let open = springboard.buttons["Open"]
        if open.waitForExistence(timeout: 5) { open.tap() }
        app.buttons["Add"].firstMatch.waitAndTap()
        let anyway = app.alerts.buttons["Add Anyway"]
        if anyway.waitForExistence(timeout: 2) { anyway.tap() }
    }

    // MARK: Driving

    var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    var approveButton: XCUIElement { app.buttons["approval-approve"].firstMatch }

    var withdrawn: XCUIElement { app.staticTexts["approval-withdrawn"].firstMatch }
    var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    /// iOS asks once whether the app may use Face ID at all.
    func allowFaceID() {
        for name in ["OK", "Allow"] where springboard.alerts.buttons[name].waitForExistence(timeout: 2) {
            springboard.alerts.buttons[name].tap()
            return
        }
    }

    /// A look from before iOS asks is lost, and when it asks depends on how busy
    /// the machine is.
    func look(matches: Bool, until done: () -> Bool) {
        for _ in 0..<12 {
            if done() { return }
            FaceID.look(matches: matches)
            pause(1.5)
        }
    }

    func readToTheEnd() {
        let scrolls = app.scrollViews.containing(.staticText, identifier: "approval-command").firstMatch
        for _ in 0..<40 where !approveButton.isEnabled { scrolls.swipeUp() }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: approveButton)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
    }

    /// How much of a part of the screen is as bright as text on the dark ground
    /// of a command. A label says what is there for VoiceOver, not whether iOS
    /// drew it.
    func brightShare(of part: CGRect) throws -> Double {
        // The pixels stand as the user sees them; the image's own size and
        // orientation are those of the device held upright.
        let screen = try XCTUnwrap(app.screenshot().image.cgImage)
        let scale = CGFloat(screen.width) / app.frame.width
        XCTAssertEqual(CGFloat(screen.height), app.frame.height * scale, accuracy: 2)
        let picture = try XCTUnwrap(screen.cropping(to: part.applying(CGAffineTransform(scaleX: scale, y: scale))))
        var pixels = [UInt8](repeating: 0, count: picture.width * picture.height)
        let context = try XCTUnwrap(
            CGContext(
                data: &pixels, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: picture.width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        context.flush()
        return Double(pixels.filter { $0 > 130 }.count) / Double(max(pixels.count, 1))
    }

    /// What the app proposes to call this device's key at the Mac.
    var suggestedName: String { UIDevice.current.userInterfaceIdiom == .pad ? "my-ipad" : "my-phone" }

    @discardableResult
    func scroll(to element: XCUIElement) -> XCUIElement {
        _ = element.waitForExistence(timeout: 3)
        let list = app.collectionViews["approvals-page"]
        for _ in 0..<15 where !element.exists || !element.isHittable { list.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists)
        return element
    }

    func leaveAndReturn() {
        XCUIDevice.shared.press(.home)
        pause(2)
        app.activate()
    }

    func waitFor(_ what: String, seconds: Int = 20, _ condition: () -> Bool) {
        for _ in 0..<(seconds * 4) {
            if condition() { return }
            pause(0.25)
        }
        XCTAssertTrue(condition(), what)
    }

    func pause(_ seconds: TimeInterval) { _ = XCTWaiter.wait(for: [expectation(description: "")], timeout: seconds) }

    func save(_ name: String) {
        guard let folder = values["SHOTS_DIR"] else { return }
        pause(0.7)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(filePath: folder).appending(path: "approval-\(name).png"))
    }
}

extension XCUIElement {
    @MainActor func waitAndTap() {
        // One that exists can still be where nothing can hit it, as after a
        // turn of the device.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: self)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed, "\(self) can be tapped")
        tap()
    }
}

/// The simulator's Face ID, as its Features menu drives it.
enum FaceID {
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
