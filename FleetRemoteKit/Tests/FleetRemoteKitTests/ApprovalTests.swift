import CryptoKit
import Foundation
import LocalAuthentication
import Testing

@testable import FleetRemoteKit

private let id = ApprovalVectors.id

/// The plain request with one part changed.
private func plain(_ old: String, _ new: String) -> Data {
    let text = ApprovalVectors.plain.request
    precondition(text.contains(old), "the vector has no \(old)")
    return Data((text.replacingOccurrences(of: old, with: new) + "\n").utf8)
}

private func request(_ arguments: [String]) throws -> ApprovalRequest {
    let list = String(decoding: try JSONEncoder().encode(arguments), as: UTF8.self)
    return try ApprovalRequest(bytes: plain(#"["sudo","/usr/bin/true"]"#, list))
}

@Suite struct ApprovalRequestTests {
    @Test func readsWhatTheModuleWrites() throws {
        let request = try ApprovalRequest(bytes: ApprovalVectors.plain.bytes)
        #expect(request.id == id)
        #expect((request.created, request.expires) == (1000, 1060))
        #expect(request.host == "example-mac")
        #expect((request.user, request.uid, request.service) == ("dev", 501, "sudo"))
        #expect((request.terminal, request.pane, request.folder, request.parent) == ("/dev/ttys003", "%3", "/srv/project", "bash"))
        #expect(request.arguments == ["sudo", "/usr/bin/true"])
        #expect(request.environment.map(\.name) == ["PATH"])
        #expect(!request.isTruncated)
        #expect(request.warnings == [.environment(["PATH"])])

        let bare = try ApprovalRequest(bytes: ApprovalVectors.noVariables.bytes)
        #expect(bare.environment.isEmpty && bare.warnings.isEmpty && bare.pane.isEmpty)
        #expect(try ApprovalRequest(bytes: ApprovalVectors.truncated.bytes).isTruncated)
        #expect(try ApprovalRequest(bytes: ApprovalVectors.truncated.bytes).arguments.count == 64)
    }

    @Test func bringsEveryCharacterBack() throws {
        let request = try ApprovalRequest(bytes: ApprovalVectors.hidden.bytes)
        #expect(
            request.arguments == [
                "sudo", "-HE", "rm", "a b", "two\nlines", "x\u{202E}y\u{200B}", "q\"\\", "", "bad\u{FFFD}byte", "tag\u{E0041}",
            ])
        #expect(request.folder == "/srv/caf\u{E9} \u{65E5}\u{672C}")
        #expect(request.environment.map(\.name) == ["HOME", "EDITOR", "PATH"])
        #expect(request.environment[1].value == "vim -u NONE")
        #expect(
            request.warnings == [
                .hiddenVariables(option: "-HE"),
                .hiddenCharacters(["\n", "\u{202E}", "\u{200B}", "\u{E0041}"]),
                .unusualCharacters(["\u{FFFD}", "\u{E9}", "\u{65E5}", "\u{672C}"]),
                .environment(["HOME", "EDITOR", "PATH"]),
            ])
    }

    @Test(arguments: [
        ApprovalVectors.plain, ApprovalVectors.noVariables, ApprovalVectors.hidden, ApprovalVectors.truncated,
        ApprovalVectors.withProcess,
    ])
    func signsTheBytesThatArrived(vector: ApprovalVectors.Vector) throws {
        let message = try ApprovalRequest(bytes: vector.bytes).signedMessage
        #expect(message == Data("fleet-approve-v1\n\(id)\n\(vector.hash)\napprove\n".utf8))
    }

    /// Once the Mac runs out of room it sends the variables that are left with
    /// nothing in them.
    @Test func aCutVariableIsNoEmptyOne() throws {
        let cut = plain(#""env":{"PATH":"/opt/homebrew/bin:/usr/bin:/bin"},"#, #""env":{"HOME":"/tmp/x","EDITOR":"","PATH":""},"truncated":true,"#)
        #expect(try ApprovalRequest(bytes: cut).warnings == [.truncated, .environment(["HOME", "EDITOR", "PATH"])])
        let empty = plain(#""env":{"PATH":"/opt/homebrew/bin:/usr/bin:/bin"},"#, #""env":{"EDITOR":"","PATH":""},"#)
        #expect(try ApprovalRequest(bytes: empty).warnings.isEmpty)
    }

    @Test func takesNoMoreThanTheModuleSends() throws {
        let long = String(repeating: "x", count: 4000)
        #expect(throws: ApprovalRefusal.malformed("its “cwd” is too long")) { try ApprovalRequest(bytes: plain("/srv/project", long)) }
        #expect(throws: ApprovalRefusal.malformed("its “parent” is too long")) {
            try ApprovalRequest(bytes: plain(#""parent":"bash""#, #""parent":"\#(long)""#))
        }
        #expect(throws: ApprovalRefusal.malformed("its command or its variables are too long")) {
            try request(["sudo", long, long, long, long])
        }
        #expect(try request(["sudo", long, long, long]).arguments.count == 4)
        // Quick, however many fields there are.
        let fields = (0..<5000).map { #""k\#($0)":1"# }.joined(separator: ",")
        #expect(throws: ApprovalRefusal.malformed("it has too many fields")) { try ApprovalRequest(bytes: Data("{\(fields)}\n".utf8)) }
        #expect(throws: ApprovalRefusal.malformed("the list of approvers is too long")) {
            try Approver.list(from: Data(repeating: 0x20, count: 70_000))
        }
    }

    /// Named one by one they would fill many screens and hide the rest there.
    @Test func refusesWhatIsMostlyHidden() throws {
        let nothing = #"\u0000"#
        func hiding(_ count: Int) throws -> ApprovalRequest {
            try ApprovalRequest(bytes: plain(#""cwd":"/srv/project""#, #""cwd":"\#(String(repeating: nothing, count: count))""#))
        }
        #expect(try hiding(200).folder.count == 200)
        #expect(throws: ApprovalRefusal.tooMuchHidden(201)) { try hiding(201) }
        // Wherever they stand, and in all of it together.
        #expect(throws: ApprovalRefusal.tooMuchHidden(202)) {
            try request(["sudo", "true", String(repeating: "\u{202E}", count: 101), String(repeating: "\u{200B}", count: 101)])
        }
        #expect(ApprovalRefusal.tooMuchHidden(2500).localizedDescription.contains("2500 characters that would not show"))
    }

    /// Two spellings of one request say the same and are not the same.
    /// It came later, and Macs without it are still there.
    @Test func takesTheProcessWithOrWithout() throws {
        #expect(try ApprovalRequest(bytes: ApprovalVectors.plain.bytes).process == nil)
        #expect(try ApprovalRequest(bytes: ApprovalVectors.withProcess.bytes).process == 94_918)
        for (old, new) in [(#""uid":501,"#, #""uid":501,"pid":4711,"#), (#""parent":"bash""#, #""parent":"bash","pid":4711"#)] {
            let request = try ApprovalRequest(bytes: plain(old, new))
            #expect(request.process == 4711)
            #expect(request.bytes == plain(old, new), "what is signed holds it too")
        }
    }

    @Test func neverSignsACopyOfItsOwn() throws {
        let other = try ApprovalRequest(bytes: plain("/usr/bin/true", #"\/usr\/bin\/\u0074rue"#))
        let same = try ApprovalRequest(bytes: ApprovalVectors.plain.bytes)
        #expect(other.arguments == same.arguments)
        #expect(other.signedMessage != same.signedMessage)
        #expect(other.signedMessage.count == same.signedMessage.count)
        let hash = SHA256.hash(data: other.bytes).map { String(format: "%02x", $0) }.joined()
        #expect(String(decoding: other.signedMessage, as: UTF8.self).contains(hash))
    }

    @Test(arguments: [
        (#""v":1"#, #""v":2"#, "format 2"), (#""v":1"#, #""v":"1""#, "version"), (#""v":1,"#, "", "version"),
        (#""user":"dev""#, #""user":"dev","user":"root""#, "“user” more than once"),
        (#""user":"dev""#, #""user":"dev","us\u0065r":"root""#, "“user” more than once"),
        (#""env":{"PATH":"#, #""env":{"PATH":"/x","PATH":"#, "“PATH” more than once"),
        (#""tty":"/dev/ttys003","#, "", "not those of version 1"),
        (#""parent":"bash""#, #""parent":"bash","note":"harmless""#, "not those of version 1"),
        (#""uid":501,"service":"sudo""#, #""service":"sudo","uid":501"#, "not those of version 1"),
        (#""uid":501"#, #""uid":501.0"#, "number"), (#""uid":501"#, #""uid":-1"#, "not JSON"),
        (#""uid":501,"#, #""uid":501,"pid":"1","#, "number"), (#""uid":501,"#, #""uid":501,"pid":1,"pid":2,"#, "more than once"),
        (#""uid":501"#, #""uid":0501"#, "number"), (#""uid":501"#, #""uid":9999999999"#, "who asks"),
        (#""expires":1060"#, #""expires":99999999999999999999"#, "number"), (#""expires":1060"#, #""expires":999"#, "before"),
        (id, "0123456789ABCDEF0123456789abcdef", "“id”"), (#"def0123456789abcdef","created"#, #"def","created"#, "“nonce”"),
        (#"["sudo","/usr/bin/true"]"#, "[]", "no command"), (#"["sudo","/usr/bin/true"]"#, #"["sudo",1]"#, "not text"),
        (#"["sudo","/usr/bin/true"]"#, #""sudo true""#, "no command"),
        (#""PATH":"#, #""LD_PRELOAD":"#, "five variables"), (#"{"PATH":"/opt"#, #"{"PATH":"/a","HOME":"/opt"#, "five variables"),
        (#""pane":"%3""#, #""pane":"%3;x""#, "“pane”"), (#""pane":"%3""#, #""truncated":false,"pane":"%3""#, "“truncated”"),
        ("/usr/bin/true", #"\ud800x"#, "half a character"), ("/usr/bin/true", #"\udc41\ud800"#, "half a character"),
        ("/usr/bin/true", #"\x41"#, "escape"), ("/usr/bin/true", "a\tb", "control character"),
        ("/usr/bin/true", "a\nb", "one whole line"), (#""parent":"bash"}"#, #""parent":"bash"} {}"#, "after its end"),
        (#""parent":"bash"}"#, #""parent":"bash""#, "ends too early"), (#""host":"example-mac""#, #""host":"""#, "who asks"),
        (#"["sudo","/usr/bin/true"]"#, "[" + String(repeating: #""a","#, count: 64) + #""a"]"#, "no command"),
        (#"["sudo","/usr/bin/true"]"#, "[[[[[[[1]]]]]]]", "too deeply"),
    ])
    func refusesWhatIsNotVersionOne(old: String, new: String, reason: String) {
        let failure = #expect(throws: ApprovalRefusal.self) { try ApprovalRequest(bytes: plain(old, new)) }
        #expect(failure?.localizedDescription.contains(reason) == true, "\(failure?.localizedDescription ?? "accepted")")
    }

    @Test func refusesWhatIsNotOneWholeLineOfText() {
        let good = ApprovalVectors.plain.bytes
        #expect(throws: ApprovalRefusal.self) { try ApprovalRequest(bytes: good.dropLast()) }
        #expect(throws: ApprovalRefusal.self) { try ApprovalRequest(bytes: good + [0x0A]) }
        #expect(throws: ApprovalRefusal.self) { try ApprovalRequest(bytes: good.dropLast() + [0x0D, 0x0A]) }
        #expect(throws: ApprovalRefusal.self) { try ApprovalRequest(bytes: Data()) }
        #expect(throws: ApprovalRefusal.self) { try ApprovalRequest(bytes: Data(repeating: 0x20, count: 70_000) + good) }
        var broken = good
        broken.replace(Data("bash".utf8), with: Data([0x62, 0xFF, 0x73, 0x68]))
        #expect(throws: ApprovalRefusal.malformed("it holds bytes that are not text")) { try ApprovalRequest(bytes: broken) }
    }

    @Test func belongsToTheMacItCameFrom() throws {
        let request = try ApprovalRequest(bytes: ApprovalVectors.plain.bytes)
        try request.check(announcedAs: id, from: "example-mac")
        #expect(throws: ApprovalRefusal.wrongID) {
            try request.check(announcedAs: String(repeating: "a", count: 32), from: "example-mac")
        }
        #expect(throws: ApprovalRefusal.otherHost(named: "example-mac", expected: "other-mac")) {
            try request.check(announcedAs: id, from: "other-mac")
        }
        #expect(throws: ApprovalRefusal.otherHost(named: "example-mac", expected: nil)) {
            try request.check(announcedAs: id, from: nil)
        }
        let su = try ApprovalRequest(bytes: plain(#""service":"sudo""#, #""service":"su""#))
        #expect(throws: ApprovalRefusal.otherService("su")) { try su.check(announcedAs: id, from: "example-mac") }
        // One accented letter, spelled in two ways that Swift calls equal.
        let accented = try ApprovalRequest(bytes: plain("example-mac", "e\u{301}xample"))
        #expect(throws: ApprovalRefusal.self) { try accented.check(announcedAs: id, from: "\u{E9}xample") }
    }
}

@Suite struct ApprovalAnswerTests {
    @Test func isTheLineOfTheProtocol() throws {
        let request = try ApprovalRequest(bytes: ApprovalVectors.plain.bytes)
        let key = P256.Signing.PrivateKey()
        let signature = try key.signature(for: request.signedMessage).derRepresentation
        let fingerprint = HostKeyFingerprint(wireKey: ApprovalKey.wireKey(of: key.publicKey.x963Representation))
        let answer = ApprovalAnswer.approve(request, key: fingerprint, signature: signature)
        // What `approvals respond` checks before it takes one.
        let form = /\{"v":1,"id":"[0-9a-f]{32}","decision":"approve","key":"SHA256:[A-Za-z0-9+\/]{43}","sig":"[A-Za-z0-9+\/]{16,200}={0,2}"\}/
        #expect(answer.line.wholeMatch(of: form) != nil)
        let parsed = try P256.Signing.ECDSASignature(derRepresentation: signature)
        #expect(key.publicKey.isValidSignature(parsed, for: Data("fleet-approve-v1\n\(id)\n\(ApprovalVectors.plain.hash)\napprove\n".utf8)))
        #expect(ApprovalAnswer.deny(id: id)?.line == #"{"v":1,"id":"\#(id)","decision":"deny"}"#)
        #expect(ApprovalAnswer.deny(id: "x\",\"v\":2") == nil)
    }

    #if os(macOS)
        /// Give the path of fleet's compiled test/phone-approval/harness.m, and
        /// the Mac's own code judges what the app writes.
        @Test(.enabled(if: ProcessInfo.processInfo.environment["FLEET_APPROVE_HARNESS"] != nil))
        func theModuleTakesIt() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "approve-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root.appending(path: "approvers"), withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let key = P256.Signing.PrivateKey()
            let wire = ApprovalKey.wireKey(of: key.publicKey.x963Representation)
            try "ecdsa-sha2-nistp256 \(wire.base64EncodedString()) test\n"
                .write(to: root.appending(path: "approvers/phone.pub"), atomically: true, encoding: .utf8)

            func decide(_ line: String, _ bytes: Data, now: Int = 1001) throws -> String {
                let (requestFile, answerFile) = (root.appending(path: "q"), root.appending(path: "a"))
                try bytes.write(to: requestFile)
                try (line + "\n").write(to: answerFile, atomically: true, encoding: .utf8)
                let process = Process()
                let pipe = Pipe()
                process.executableURL = URL(filePath: ProcessInfo.processInfo.environment["FLEET_APPROVE_HARNESS"]!)
                process.arguments = ["decide", root.path, id, requestFile.path, "1060", "\(now)", answerFile.path]
                process.standardOutput = pipe
                try process.run()
                process.waitUntilExit()
                return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            for vector in [ApprovalVectors.plain, .hidden, .truncated, .noVariables] as [ApprovalVectors.Vector] {
                let request = try ApprovalRequest(bytes: vector.bytes)
                let answer = ApprovalAnswer.approve(
                    request, key: HostKeyFingerprint(wireKey: wire),
                    signature: try key.signature(for: request.signedMessage).derRepresentation)
                #expect(try decide(answer.line, vector.bytes) == "approved phone")
                #expect(try decide(answer.line, vector.bytes, now: 1061).hasPrefix("expired"))
                var changed = vector.bytes
                changed.replace(Data(#""uid":501"#.utf8), with: Data(#""uid":502"#.utf8))
                #expect(try decide(answer.line, changed).hasPrefix("bad-signature"))
            }
            #expect(try decide(ApprovalAnswer.deny(id: id)!.line, ApprovalVectors.plain.bytes).hasPrefix("denied"))
        }
    #endif
}

extension ApprovalVectors.Vector {
    static var plain: Self { ApprovalVectors.plain }
    static var hidden: Self { ApprovalVectors.hidden }
    static var truncated: Self { ApprovalVectors.truncated }
    static var noVariables: Self { ApprovalVectors.noVariables }
}

@Suite struct SudoCommandLineTests {
    @Test(arguments: [
        (["sudo", "-E", "make"], "-E"), (["sudo", "-HE", "make"], "-HE"), (["sudo", "-nE", "make"], "-nE"),
        (["sudo", "--preserve-env", "make"], "--preserve-env"), (["sudo", "--preserve-env=HOME", "make"], "--preserve-env=HOME"),
        (["sudo", "--preserve-e=HOME", "make"], "--preserve-e=HOME"), (["sudo", "--preserve", "make"], "--preserve"),
        (["sudo", "-u", "dev", "-E", "make"], "-E"), (["sudo", "A=b", "-E", "make"], "-E"),
        (["sudo", "-h", "localhost", "-E", "make"], "-E"), (["sudo", "-qE", "make"], "-qE"),
        // The accent makes one character of the last hyphen and itself.
        (["sudo", "--preserve-env=\u{301}A", "make"], "--preserve-env=\u{301}A"),
    ])
    func seesTheOptionThatPassesVariablesOn(arguments: [String], option: String) throws {
        #expect(try request(arguments).warnings.contains(.hiddenVariables(option: option)))
    }

    @Test(arguments: [
        ["sudo", "sed", "-E", "s/a/b/"], ["sudo", "--", "-E"], ["sudo", "-u", "-E", "true"], ["sudo", "-uE", "true"],
        ["sudo", "-p", "-E", "true"], ["sudo", "/bin/x=y", "-E"], ["sudo", "--user", "--preserve-env", "true"], ["sudo", "-"],
        ["sudo", "--preserve-groups", "true"], ["sudo"], ["sudo", "-u"],
    ])
    func leavesTheCommandsOwnOptionsAlone(arguments: [String]) throws {
        let warnings = try request(arguments).warnings
        #expect(!warnings.contains { if case .hiddenVariables = $0 { true } else { false } })
    }

    @Test(arguments: [
        (["sudo", "true"], "root"), (["sudo", "-u", "dev", "true"], "dev"), (["sudo", "-udev", "true"], "dev"),
        (["sudo", "-Hu", "dev", "true"], "dev"), (["sudo", "--user=dev", "true"], "dev"), (["sudo", "--us", "dev", "true"], "dev"),
        (["sudo", "-u", "a", "-u", "b", "true"], "b"), (["sudo", "-u", "a", "-g", "staff", "true"], "a"),
        (["sudo", "id", "-u", "dev"], "root"), (["sudo", "-u", "#501", "true"], "#501"),
        // What looks like a variable or an option here is the command.
        (["sudo", "=x", "-u", "dev", "true"], "root"), (["sudo", "-p", "--", "./A=b", "-u", "dev", "true"], "root"),
        (["sudo", "-p", "--", "-u", "dev", "true"], "dev"), (["sudo", "-h", "/a=b", "-u", "dev", "true"], "dev"),
    ])
    func knowsWhoItRunsAs(arguments: [String], user: String) throws {
        #expect(try request(arguments).runsAs == user)
    }

    @Test func namesWhatTheCommandLineSets() throws {
        let line = ["sudo", "EDITOR=/tmp/x", "-n", "DYLD_INSERT_LIBRARIES=/tmp/y", "EDITOR=z", "visudo", "A=b"]
        #expect(try request(line).warnings.contains(.assignments(["EDITOR", "DYLD_INSERT_LIBRARIES"])))
        #expect(try request(["sudo", "env", "A=b"]).warnings.contains { if case .assignments = $0 { true } else { false } } == false)
    }

    @Test(arguments: [
        ["sudo", "-e", "/etc/hosts"], ["sudo", "--edit", "/etc/hosts"], ["sudo", "-ne", "hosts"],
    ])
    func seesThatFilesAreEdited(arguments: [String]) throws {
        let request = try request(arguments)
        #expect(request.editedFiles == [arguments.last!] && !request.isLookedUp)
        #expect(request.warnings.contains(.editsFiles))
    }

    @Test func seesAnotherName() throws {
        #expect(try request(["true", "rm"]).warnings.contains(.otherName("true")))
        #expect(try request(["", "rm"]).warnings.contains(.otherName("")))
        // The Mac asks only for one that really is sudo, so this one runs a
        // command, whatever it calls itself.
        let edit = try request(["sudoedit", "/tmp/x"])
        #expect(edit.editedFiles == nil && edit.warnings.contains(.otherName("sudoedit")))
        #expect(try request(["sudo", "-He", "-u", "dev", "a", "b"]).editedFiles == ["a", "b"])
        #expect(try request(["/usr/bin/sudo", "sed", "-e", "x"]).warnings == [.environment(["PATH"])])
    }

    /// What one runs is typed into it, or stands in a file or a text of its own.
    @Test(arguments: [
        ["sudo", "sh"], ["sudo", "/bin/bash", "/tmp/x"], ["sudo", "-n", "zsh", "-c", "true"], ["sudo", "/opt/x/bin/fish"],
        ["sudo", "dash"], ["sudo", "ksh"], ["sudo", "/bin/tcsh"], ["sudo", "csh"], ["sudo", "su", "-"], ["sudo", "/usr/bin/su", "dev"],
        ["sudo", "A=b", "-u", "dev", "--", "sh"],
        // The Mac's file system makes no difference between these.
        ["sudo", "/bin/BASH"], ["sudo", "Su"],
    ])
    func seesAShell(arguments: [String]) throws {
        #expect(try request(arguments).warnings.contains(.rootShell))
    }

    @Test(arguments: [
        ["sudo", "/usr/bin/true", "sh"], ["sudo", "sh.txt"], ["sudo", "/bin/sh/true"], ["sudo", "sudo", "-V"], ["sudo", "-e", "sh"],
        ["sudo", "ssh", "host"], ["sudo", ""],
    ])
    func seesNoShellWhereNoneIs(arguments: [String]) throws {
        #expect(try request(arguments).warnings.contains(.rootShell) == false)
    }

    @Test func saysTheRest() throws {
        let group = try request(["sudo", "-g", "staff", "true"])
        #expect((group.runsAs, group.runsInGroup) == ("dev", "staff"))
        #expect(try request(["sudo", "-i"]).warnings.contains(.rootShell))
        #expect(try request(["sudo", "--log", "x"]).warnings.contains(.rootShell) == false)
        #expect(try request(["sudo", "--shell"]).warnings.contains(.rootShell))
        #expect(try request(["sudo", "--future", "x"]).warnings.contains(.unknownOption("--future")))
        #expect(try request(["sudo", "-u", "dev", "brew", "a/b"]).isLookedUp)
        #expect(try request(["sudo", "/usr/bin/true"]).isLookedUp == false)
        #expect(try request(["sudo", "-v"]).isLookedUp == false)
    }
}

@Suite struct VisibleTextTests {
    @Test(arguments: [
        ("plain text", "plain text"), (" a  b ", "␣a␣␣b␣"), ("a\tb\n", "a⟨U+0009⟩b⟨U+000A⟩"), ("x\u{202E}y", "x⟨U+202E⟩y"),
        ("\u{1B}[2J", "⟨U+001B⟩[2J"), ("a\u{A0}b\u{2003}c", "a⟨U+00A0⟩b⟨U+2003⟩c"), ("\u{E0041}", "⟨U+E0041⟩"), ("", ""),
        ("e\u{301}", "e\u{301}"), ("e\u{301}\u{301}\u{301}\u{301}", "e\u{301}\u{301}\u{301}⟨U+0301⟩"), ("\u{E000}", "⟨U+E000⟩"),
    ])
    func namesWhatWouldNotShow(text: String, shown: String) {
        #expect(VisibleText(text).flat == shown)
    }

    /// Every character that the Mac's module writes as an escape.
    @Test func coversTheModulesList() throws {
        let ranges: [ClosedRange<UInt32>] = [
            0x00...0x1F, 0x7F...0x9F, 0xAD...0xAD, 0x034F...0x034F, 0x061C...0x061C, 0x115F...0x1160, 0x17B4...0x17B5,
            0x180B...0x180F, 0x200B...0x200F, 0x2028...0x202E, 0x2060...0x206F, 0x2800...0x2800, 0x3164...0x3164,
            0xFE00...0xFE0F, 0xFEFF...0xFEFF, 0xFFA0...0xFFA0, 0xFFF0...0xFFFB, 0x1BCA0...0x1BCA3, 0x1D173...0x1D17A,
            0xE0000...0xE0FFF,
        ]
        for scalar in ranges.joined().compactMap(Unicode.Scalar.init) {
            #expect(VisibleText(String(Character(scalar))).hidden == [scalar], "\(scalar.code)")
        }
    }

    @Test func countsWhatHides() {
        #expect(VisibleText("a\u{0}b\u{0}\u{202E} ").hiddenCount == 3)
        #expect(VisibleText("a b", marking: .all).hiddenCount == 0)
    }

    @Test func aSpaceInAnArgumentIsNoGapBetweenTwo() {
        #expect(VisibleText("a b", marking: .all).runs == [.plain("a"), .mark("␣"), .plain("b")])
        #expect(VisibleText("a b").runs == [.plain("a b")])
        #expect("\u{202E}".unicodeScalars.first?.described == "U+202E right-to-left override")
    }
}

@Suite struct ApprovalWatchTests {
    @Test func readsBothLines() throws {
        #expect(try ApprovalEvent(line: Data(#"{"heartbeat":1766860000}"#.utf8)) == .heartbeat(1_766_860_000))
        let bytes = ApprovalVectors.plain.bytes
        let line = #"{"id":"\#(id)","request":"\#(bytes.base64EncodedString())"}"#
        #expect(try ApprovalEvent(line: Data(line.utf8)) == .request(id: id, bytes: bytes))
        for bad in [
            "", "{}", "hello", #"{"heartbeat":"1"}"#, #"{"heartbeat":1,"heartbeat":2}"#, #"{"id":"\#(id)","request":"%%"}"#,
            #"{"id":"x","request":""}"#, #"{"id":"\#(id)","request":"","hash":"00"}"#, #"{"gone":"\#(id)","gone":"\#(id)"}"#,
            #"{"new":1,"id":"\#(id)","request":""}"#, #"{"request":"","id":"\#(id)"}"#, #"["gone"]"#,
        ] {
            #expect(throws: ApprovalRefusal.self, "\(bad)") { try ApprovalEvent(line: Data(bad.utf8)) }
        }
    }

    @Test func readsWhatOnlyInforms() throws {
        func read(_ line: String) throws -> ApprovalEvent? { try ApprovalEvent(line: Data(line.utf8)) }
        #expect(try read(#"{"gone":"\#(id)"}"#) == .gone(id: id))
        #expect(try read(#"{"gone":"\#(id)","reason":"cancelled"}"#) == .gone(id: id), "a newer Mac may say more")
        #expect(
            try read(#"{"about":"\#(id)","tool":"Claude Code","session":"hub","pane":"2:1.3","title":"","why":"Install it"}"#)
                == .about(id: id, Asker(tool: "Claude Code", session: "hub", pane: "2:1.3", why: "Install it")))
        #expect(try read(#"{"about":"\#(id)","tool":7,"session":null}"#) == .about(id: id, Asker()))
        // What it does not know, or cannot use, is no reason to stop listening.
        for line in [#"{"weather":"rain","id2":1}"#, #"{"gone":"x"}"#, #"{"gone":1}"#, #"{"about":["\#(id)"]}"#] {
            #expect(try read(line) == nil, "\(line)")
        }
        guard case .about(_, let long)? = try read(#"{"about":"\#(id)","why":"\#(String(repeating: "a", count: 5000))"}"#) else {
            Issue.record("not read")
            return
        }
        #expect(long.why.count == 601 && long.why.last == "…")
    }

    @Test func namesWhoAsks() {
        func words(_ asker: Asker) -> String {
            asker.name.map { part in
                switch part {
                case .app(let text): text
                case .its(let text): "<\(text)>"
                }
            }.joined()
        }
        #expect(words(Asker(tool: "Claude Code", session: "hub", title: "x")) == "<Claude Code>, session <hub>")
        #expect(words(Asker(session: "hub")) == "Session <hub>")
        #expect(words(Asker(tool: "Codex", title: "build")) == "<Codex>, <build>")
        #expect(words(Asker(tool: "Codex")) == "<Codex>")
        #expect(words(Asker(title: "build")) == "<build>")
        #expect(words(Asker(pane: "1:0.0", why: "because")).isEmpty)
        #expect(Asker().isEmpty && !Asker(why: "x").isEmpty)
    }

    @Test func putsLinesTogether() throws {
        var reader = LineReader(longest: 10)
        let lines = [try reader.add(Array("ab".utf8)), try reader.add(Array("c\nde\nf".utf8)), try reader.add(Array("\n".utf8))]
        #expect(lines == [[], [Data("abc".utf8), Data("de".utf8)], [Data("f".utf8)]])
        #expect(throws: HostClient.WatchFailure.self) { try reader.add(Array(repeating: 0x61, count: 11)) }
    }

    @Test func listsWhoCanApprove() throws {
        let key = "SHA256:" + String(repeating: "A", count: 43)
        let list = try Approver.list(
            from: Data(#"[{"name":"my-phone","fingerprint":"\#(key)","added":1766860000},{"name":"broken","fingerprint":null,"added":0}]"#.utf8))
        #expect(list.map(\.name) == ["my-phone", "broken"])
        #expect(list[0].fingerprint?.description == key && list[0].added != nil)
        #expect(list[1].fingerprint == nil && list[1].added == nil)
        #expect(try Approver.list(from: Data("[]\n".utf8)).isEmpty)
        for (name, isPlain) in [("my-phone-2", true), ("x; rm", false), ("-x", false), ("Phone", false), ("", false), ("a\n", false)] {
            #expect(Approver(name: name, fingerprint: nil, added: nil).hasPlainName == isPlain)
        }
        for bad in ["", "{}", #"[{"name":"a"}]"#, #"[{"name":"a","fingerprint":"MD5:x","added":1}]"#, #"[{"name":"a","name":"b","fingerprint":null}]"#] {
            #expect(throws: ApprovalRefusal.self) { try Approver.list(from: Data(bad.utf8)) }
        }
    }
}

@Suite struct ApprovalKeyTests {
    @Test func readsWhatFaceIDSays() {
        func failure(_ code: LAError.Code, changed: Bool = false) -> ApprovalKey.Failure {
            let inner = NSError(domain: LAError.errorDomain, code: code.rawValue)
            return ApprovalKey.Failure(
                signing: NSError(domain: "outer", code: 1, userInfo: [NSUnderlyingErrorKey: inner]), biometryLooksChanged: changed)
        }
        #expect(failure(.userCancel) == .cancelled)
        #expect(failure(.userCancel, changed: true) == .cancelled)
        #expect(failure(.biometryLockout) == .lockedOut)
        #expect(failure(.biometryNotEnrolled) == .noBiometry)
        #expect(failure(.authenticationFailed) == .cancelled)
        #expect(failure(.authenticationFailed, changed: true) == .biometryChanged)
        let other = NSError(domain: "CryptoTokenKit", code: -3)
        #expect(ApprovalKey.Failure(signing: other, biometryLooksChanged: true) == .biometryChanged)
        guard case .unusable = ApprovalKey.Failure(signing: other, biometryLooksChanged: false) else {
            return #expect(Bool(false), "an unknown failure is not a change of face")
        }
    }

    @Test func isMadeOnlyWhenAsked() throws {
        let storage = MemoryStorage()
        #expect(try ApprovalKeyStore(storage: storage).load() == nil)
        #expect(try storage.read() == nil)
        try storage.write(Data("{}".utf8))
        #expect(throws: ApprovalKey.Failure.self) { try ApprovalKeyStore(storage: storage).load() }
    }

    #if os(macOS)
        @Test func isAKeyThatSSHKnows() throws {
            let wire = ApprovalKey.wireKey(of: P256.Signing.PrivateKey().publicKey.x963Representation)
            let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pub")
            defer { try? FileManager.default.removeItem(at: file) }
            try "ecdsa-sha2-nistp256 \(wire.base64EncodedString()) x\n".write(to: file, atomically: true, encoding: .utf8)
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(filePath: "/usr/bin/ssh-keygen")
            process.arguments = ["-lf", file.path]
            process.standardOutput = pipe
            try process.run()
            process.waitUntilExit()
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(text.contains("256 \(HostKeyFingerprint(wireKey: wire)) "))
        }

        /// The real kind of key, where this machine can make one. It must not
        /// sign when nobody may be asked, so this never shows a question.
        @Test func neverSignsUnasked() async throws {
            guard let key = try? ApprovalKey.make() else {
                print("SKIPPED: no key bound to a finger here (no Touch ID, or the lid is closed)")
                return
            }
            let context = LAContext()
            context.interactionNotAllowed = true
            await #expect(throws: ApprovalKey.Failure.self) { try await key.sign(Data("x".utf8), in: context) }
        }
    #endif
}

@Suite struct ApprovalClientTests {
    private func client(_ connections: FakeConnection...) -> HostClient {
        var host = RemoteHost.example
        host.addresses = [HostAddress(host: "192.0.2.10", network: .tailscale)]
        return HostClient(host: host, connector: FakeConnector(connections), commandTimeout: .milliseconds(300), probeTimeout: .milliseconds(100))
    }

    private func says(_ status: Int, _ output: String = "", _ error: String = "") -> FakeConnection {
        FakeConnection { _ in CommandResult(status: status, output: Data(output.utf8), errorText: error) }
    }

    private let deviceKey = HostKeyFingerprint(keyA)!
    private static let off = "phone-access: phone approval is not on for this Mac: sc.features.phoneApproval = true; then nix-switch\n"
    private static let busy = "phone-access: another 'approvals watch' is already listening for this user\n"

    @Test func knowsWhetherAMacAsksPhones() async throws {
        let on = says(0, "{\"heartbeat\":1}\n")
        #expect(try await client(on).offersApprovals())
        #expect(on.inputs == [[]], "its input ends at once, so that it lets go again")
        #expect(try await client(says(4, "", Self.busy)).offersApprovals())
        #expect(on.commands[0].hasSuffix("approvals watch --json'"), "a device without a key names none")
        await #expect(throws: HostClient.WatchFailure.turnedOff) { try await client(says(3, "", Self.off)).offersApprovals() }
        for no in [says(127), says(2, "", "usage: phone-access ...")] {
            #expect(try await client(no).offersApprovals() == false)
        }
        await #expect(throws: HostClient.WatchFailure.ended("/var/db/x is not there: run nix-switch")) {
            try await client(says(1, "", "phone-access: /var/db/x is not there: run nix-switch\n")).offersApprovals()
        }
        #expect(try await client(says(127)).approvers() == nil)
        #expect(try await client(says(0, "[]")).approvers() == [])
    }

    @Test func asksNothingOfAHostWithoutPhoneAccess() async throws {
        let connection = says(0, "[]")
        var host = RemoteHost.example
        host.tmuxSocket = "mine"
        let client = HostClient(host: host, connector: FakeConnector([connection]))
        #expect(try await client.approvers() == nil)
        #expect(try await client.offersApprovals() == false)
        await #expect(throws: HostClient.WatchFailure.notOffered) { try await client.watchApprovals(key: deviceKey) { _ in } }
        #expect(connection.commands.isEmpty)
    }

    @Test func listensUntilItIsStopped() async throws {
        let process = FakeProcess()
        let connection = FakeConnection(processes: [process]) { _ in CommandResult(status: 0, output: Data()) }
        let client = client(connection)
        let (events, sink) = AsyncStream<ApprovalEvent>.makeStream()
        let watching = Task { try await client.watchApprovals(key: deviceKey) { sink.yield($0) } }
        let bytes = ApprovalVectors.plain.bytes
        process.say("{\"heartbeat\":5}\n{\"weather\":\"rain\"}\n{\"id\":\"\(id)\",\"req")
        process.say("uest\":\"\(bytes.base64EncodedString())\"}\n")
        var iterator = events.makeAsyncIterator()
        #expect(await iterator.next() == .heartbeat(5))
        #expect(await iterator.next() == .request(id: id, bytes: bytes))
        process.say("{\"gone\":\"\(id)\"}\n")
        #expect(await iterator.next() == .gone(id: id))
        #expect(!process.isClosed)
        #expect(connection.commands.last?.hasSuffix("approvals watch --json --key=\(deviceKey)'") == true)
        watching.cancel()
        await #expect(throws: CancellationError.self) { try await watching.value }
        #expect(process.isClosed, "or the Mac goes on asking a phone that is not there")
        #expect(!connection.isClosed, "a terminal may be using it")
    }

    @Test func saysWhyListeningEnded() async throws {
        func end(_ status: Int, _ text: String) async -> (any Error)? {
            let process = FakeProcess()
            process.end(status: status, errorText: text)
            let connection = FakeConnection(processes: [process]) { _ in CommandResult(status: 0, output: Data()) }
            do { try await client(connection).watchApprovals(key: deviceKey) { _ in } } catch { return error }
            return nil
        }
        // By the status alone: the words are the Mac's to change.
        for (status, failure) in [(2, HostClient.WatchFailure.notOffered), (3, .turnedOff), (4, .elsewhere), (5, .notEnrolled)] {
            #expect(await end(status, "") as? HostClient.WatchFailure == failure)
        }
        #expect(await end(1, Self.busy) as? HostClient.WatchFailure == .ended("another 'approvals watch' is already listening for this user"))
        let told: [HostClient.WatchFailure] = [.turnedOff, .elsewhere, .notEnrolled, .noLongerOffered, .keyGone]
        #expect(Set(told.compactMap(\.errorDescription)).count == 5 && Set(told.compactMap(\.recoverySuggestion)).count == 5)
        #expect(await end(0, "") as? HostClient.WatchFailure == .ended(""))

        let silent = FakeProcess()
        let connection = FakeConnection(processes: [silent]) { _ in CommandResult(status: 0, output: Data()) }
        await #expect(throws: SSHFailure.timedOut) {
            try await client(connection).watchApprovals(key: deviceKey, silence: .milliseconds(50)) { _ in }
        }
        #expect(silent.isClosed)

        let odd = FakeProcess()
        odd.say("Welcome to example-mac\n")
        let greeting = FakeConnection(processes: [odd]) { _ in CommandResult(status: 0, output: Data()) }
        await #expect(throws: HostClient.WatchFailure.self) { try await client(greeting).watchApprovals(key: deviceKey) { _ in } }
    }

    /// Each names a program on the Mac as what may be behind it.
    @Test func sendsTheUserToLookAtTheMac() {
        #expect(HostClient.WatchFailure.noLongerOffered.recoverySuggestion?.contains("Look at the Mac before you approve or enroll") == true)
        #expect(HostClient.WatchFailure.keyGone.recoverySuggestion?.contains("ls /var/db/fleet-approve/approvers") == true)
        #expect(HostClient.WatchFailure.elsewhere.localizedDescription.contains("Another device, or a program on the Mac"))
    }

    @Test func answersOnceAndOnlyOnce() async throws {
        let answer = ApprovalAnswer.deny(id: id)!
        let good = says(0, "Answered\n")
        try await client(good).answer(answer)
        #expect(good.inputs == [Array((answer.line + "\n").utf8)])
        #expect(good.commands.allSatisfy { !$0.contains(id) }, "it is read, never part of a command")

        await #expect(throws: HostClient.AnswerFailure.refused("not a response: see docs/phone-approval.md")) {
            try await client(says(1, "", "phone-access: not a response: see docs/phone-approval.md\n")).answer(answer)
        }
        for late in ["no request with that id is waiting for you", "that request has expired"] {
            await #expect(throws: HostClient.AnswerFailure.nobodyWaits) {
                try await client(says(1, "", "phone-access: \(late)\n")).answer(answer)
            }
        }
        let lost = FakeConnection { _ in throw SSHFailure.closed }
        let spare = says(0)
        await #expect(throws: HostClient.AnswerFailure.mayHaveArrived) { try await client(lost, spare).answer(answer) }
        #expect((lost.commands.count, spare.commands.count) == (1, 0))
    }
}

@Suite struct ApprovalNameTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "book-\(UUID().uuidString).json")

    private func link(_ name: String, key: String = keyA, address: String = "100.64.0.10") throws -> PairingLink {
        try PairingLink(parsing: "fleet-remote://pair?host=\(name)&user=dev&tailscale.address=\(address)&hostkey=\(key.replacingOccurrences(of: "+", with: "%2B"))")
    }

    @Test func aHostKeepsTheNameItCallsItself() throws {
        defer { try? FileManager.default.removeItem(at: file) }
        var book = HostBook(file: file)
        let first = try book.accept(link("example-mac"), doubleChecked: false)
        #expect(book.nameInApprovals(of: first) == "example-mac")
        // Another machine of the same name: neither may speak for the other.
        let second = try book.accept(link("example-mac", key: keyB, address: "100.64.0.11"), doubleChecked: true)
        #expect(book.hosts.last?.name == "example-mac (2)")
        #expect(book.nameInApprovals(of: first) == nil && book.nameInApprovals(of: second) == nil)
        try book.remove(first)
        #expect(book.nameInApprovals(of: second) == "example-mac")
        #expect(HostBook(file: file).nameInApprovals(of: second) == "example-mac", "it is saved")
    }

    @Test func aLinkCannotTakeAnotherHostsName() throws {
        defer { try? FileManager.default.removeItem(at: file) }
        var book = HostBook(file: file)
        let desk = try book.accept(link("desk"), doubleChecked: false)
        let shed = try book.accept(link("shed", key: keyB, address: "100.64.0.11"), doubleChecked: false)
        try book.accept(link("desk", key: keyB, address: "100.64.0.11"), doubleChecked: true)
        #expect(book.nameInApprovals(of: shed) == "shed" && book.nameInApprovals(of: desk) == "desk")
        #expect(try book.review(link("desk", key: keyB, address: "100.64.0.11")).newNameInApprovals == nil)
        #expect(try book.review(link("barn", key: keyB, address: "100.64.0.11")).newNameInApprovals == "barn")
        // Renamed at the host, then paired again.
        try book.accept(link("barn", key: keyB, address: "100.64.0.11"), doubleChecked: true)
        #expect(book.nameInApprovals(of: shed) == "barn" && book.hosts.last?.name == "shed")
    }

    @Test func aListFromBeforeStillReads() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"example-mac","user":"dev","port":22,"addresses":[],"pinnedKeys":[]}"#
        let host = try JSONDecoder().decode(RemoteHost.self, from: Data(old.utf8))
        #expect(host.pairedName == nil && host.name == "example-mac")
    }
}
