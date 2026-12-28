import CryptoKit
import XCTest

/// A Mac that scripts/approval-test.sh plays: a request is a file that the test
/// writes, and the answer one that it reads and checks as the Mac's module would.
struct ScratchMac {
    let name: String
    let folder: URL
    let port: String
    let fingerprint: String

    var approve: URL { folder.appending(path: "approve") }
    private var marker: URL { approve.appending(path: "listening") }
    var isListening: Bool { FileManager.default.fileExists(atPath: marker.path) }
    /// The sshd that carries the app's watch.
    var connection: pid_t? { (try? String(contentsOf: marker, encoding: .utf8)).flatMap(pid_t.init) }
    func has(_ file: String) -> Bool { FileManager.default.fileExists(atPath: approve.appending(path: file).path) }
}

@MainActor
class StandInTestCase: ApprovalTestCase {
    var mac: ScratchMac {
        ScratchMac(name: "example-mac", folder: scratch, port: values["SCRATCH_PORT"]!, fingerprint: values["SCRATCH_FINGERPRINT"]!)
    }
    private var publicKey: P256.Signing.PublicKey!
    private(set) var fingerprint = ""

    func turnOn(_ mac: ScratchMac) throws {
        for folder in ["requests", "responses"] {
            try FileManager.default.createDirectory(at: mac.approve.appending(path: folder), withIntermediateDirectories: true)
        }
    }

    /// From the page that shows it.
    func readKey() throws {
        let fields = scroll(to: app.staticTexts["approval-key"]).label.split(separator: " ")
        XCTAssertEqual(fields.first, "ecdsa-sha2-nistp256")
        let wire = try XCTUnwrap(Data(base64Encoded: String(fields[1])))
        publicKey = try P256.Signing.PublicKey(x963Representation: wire.suffix(65))
        fingerprint = "SHA256:" + Data(SHA256.hash(data: wire)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    struct Asked {
        let id: String
        let bytes: Data
        let mac: ScratchMac
    }

    /// A waiting sudo, spelled as the Mac's module spells one.
    func ask(
        _ arguments: [String], environment: [(String, String)] = [("PATH", "/usr/bin:/bin")], truncated: Bool = false,
        host: String? = nil, lasting: Int = 60, on other: ScratchMac? = nil, folder: String = "/srv/project", pane: String = "%3",
        about: [String: String]? = nil
    ) throws -> Asked {
        let mac = other ?? mac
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
        // Macs from before the line about who asks do not name the process.
        let process = about == nil ? "" : #""pid":4711,"#
        let line =
            #"{"v":1,"id":"\#(id)","nonce":"\#(hex(32))","created":\#(now),"expires":\#(now + lasting),"host":\#(text(host ?? mac.name)),"user":"dev","uid":501,\#(process)"service":"sudo","tty":"/dev/ttys003","cwd":\#(text(folder)),"argv":["#
            + arguments.map(text).joined(separator: ",") + #"],"env":{"#
            + environment.map { "\(text($0.0)):\(text($0.1))" }.joined(separator: ",") + "},"
            + (truncated ? #""truncated":true,"# : "") + #""pane":"\#(pane)","parent":"claude"}"# + "\n"
        let requests = mac.approve.appending(path: "requests")
        func put(_ data: Data, as name: String) throws {
            let file = requests.appending(path: name)
            try data.write(to: file.appendingPathExtension("tmp"))
            try FileManager.default.moveItem(at: file.appendingPathExtension("tmp"), to: file)
        }
        if let about { try put(JSONSerialization.data(withJSONObject: about), as: "\(id).about") }
        try put(Data(line.utf8), as: "\(id).req")
        return Asked(id: id, bytes: Data(line.utf8), mac: mac)
    }

    /// Ctrl+C at the Mac.
    func cancel(_ request: Asked) throws {
        try FileManager.default.removeItem(at: request.mac.approve.appending(path: "requests/\(request.id).req"))
    }

    func answer(to request: Asked) -> [String: Any]? {
        guard let data = try? Data(contentsOf: request.mac.approve.appending(path: "responses/\(request.id).rsp")) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    func waitForAnswer(to request: Asked) throws -> [String: Any] {
        waitFor("an answer") { self.answer(to: request) != nil }
        return try XCTUnwrap(answer(to: request))
    }

    func expectApproval(of request: Asked) throws {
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

    func expectDenial(of request: Asked) throws {
        XCTAssertEqual(try waitForAnswer(to: request)["decision"] as? String, "deny")
    }
}
