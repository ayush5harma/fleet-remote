import CryptoKit
import Foundation

/// Why a request cannot be approved here, in plain words.
public enum ApprovalRefusal: Error, Hashable, Sendable, LocalizedError {
    case malformed(String)
    case newerVersion(Int64)
    case tooMuchHidden(Int)
    case wrongID
    case otherService(String)
    /// The name in the request, and the one this host is known by, if any.
    case otherHost(named: String, expected: String?)

    public var errorDescription: String? {
        switch self {
        case .malformed(let reason): "The request could not be read: \(reason)."
        case .newerVersion(let version):
            "The request uses format \(version), which this version of the app does not know. Update the app."
        case .tooMuchHidden(let count):
            "The request holds \(count) characters that would not show, such as control codes. No plain command has that many, and among them the rest is easily missed."
        case .wrongID: "The request is not the one the Mac announced."
        case .otherService(let service):
            "The request is for “\(VisibleText(service).flat.prefix(40))”. This app approves only sudo."
        case .otherHost(let named, let expected?):
            "The request says it comes from “\(VisibleText(named).flat.prefix(80))”, and this Mac is “\(expected)”. If you renamed the Mac, pair with it again."
        case .otherHost(let named, nil):
            "The request says it comes from “\(VisibleText(named).flat.prefix(80))”. Another saved entry goes by that name too and does not have the same host keys, so nothing here could tell the requests of the two apart. Remove one of them, or rename one Mac and pair with it again."
        }
    }
}

/// One waiting `sudo`, version 1 of the protocol in fleet's
/// docs/phone-approval.md. `bytes` are what arrived; everything shown is read
/// from them and everything signed is computed from them.
public struct ApprovalRequest: Hashable, Sendable, Identifiable {
    public struct Variable: Hashable, Sendable {
        public let name: String
        public let value: String
    }

    static let largest = 65_536
    private static let fields = [
        "v", "id", "nonce", "created", "expires", "host", "user", "uid", "service", "tty", "cwd", "argv", "env",
        "truncated", "pane", "parent",
    ]
    /// Three times what the module takes in: it writes a byte that is no text as
    /// a character of three. Longer ones are not from it, and would only keep
    /// this app busy.
    private static let longest = ["host": 768, "user": 768, "service": 64, "tty": 192, "cwd": 3072, "pane": 48, "parent": 192]
    private static let longestText = 3 * 4096
    /// Each is named in the text and takes the room of eight. A command with a
    /// few from a pasted name is still read; one that is mostly these is not.
    static let mostHidden = 200
    private static let variables = ["HOME", "EDITOR", "VISUAL", "SUDO_EDITOR", "PATH"]

    public let bytes: Data
    public let id: String
    public let created: Int64
    public let expires: Int64
    public let host: String
    public let user: String
    public let uid: Int64
    public let service: String
    public let terminal: String
    public let folder: String
    public let arguments: [String]
    public let environment: [Variable]
    public let isTruncated: Bool
    public let pane: String
    public let parent: String
    /// `nil` from a Mac that does not send it yet.
    public let process: Int64?

    /// Takes exactly what version 1 is: its fields, all of them, in their
    /// order. Anything else would mean that this app and the Mac do not agree
    /// on what a request says.
    public init(bytes: Data) throws(ApprovalRefusal) {
        guard bytes.count <= Self.largest else { throw .malformed("it is longer than a request can be") }
        guard bytes.last == 0x0A, bytes.filter({ $0 == 0x0A || $0 == 0x0D }).count == 1 else {
            throw .malformed("it is not one whole line")
        }
        let document: StrictJSON.Value
        do throws(StrictJSON.Malformed) { document = try StrictJSON.parse(bytes) } catch { throw .malformed(error.reason) }
        guard let members = document.members else { throw .malformed("it is not an object") }
        var values: [String: StrictJSON.Value] = [:]
        for member in members { values[member.name] = member.value }

        // First of all: another version may have other fields.
        guard let version = values["v"]?.integer else { throw .malformed("it has no version") }
        guard version == 1 else { throw .newerVersion(version) }
        // `pid` came later. Where it stands among the others changes nothing in
        // what they say.
        guard members.map(\.name).filter({ $0 != "pid" }) == Self.fields.filter({ $0 != "truncated" || values[$0] != nil }) else {
            throw .malformed("its fields are not those of version 1")
        }

        func text(_ name: String) throws(ApprovalRefusal) -> String {
            guard let value = values[name]?.string else { throw .malformed("its “\(name)” is not text") }
            guard value.utf8.count <= Self.longest[name] ?? 64 else { throw .malformed("its “\(name)” is too long") }
            return value
        }
        func number(_ name: String) throws(ApprovalRefusal) -> Int64 {
            guard let value = values[name]?.integer else { throw .malformed("its “\(name)” is not a number") }
            return value
        }

        id = try text("id")
        guard Self.isID(id) else { throw .malformed("its “id” is not one") }
        guard Self.isHex(try text("nonce"), count: 64) else { throw .malformed("its “nonce” is not one") }
        (created, expires) = (try number("created"), try number("expires"))
        guard created <= expires else { throw .malformed("it ends before it begins") }
        (host, user, uid) = (try text("host"), try text("user"), try number("uid"))
        guard !host.isEmpty, !user.isEmpty, uid <= UInt32.max else { throw .malformed("it does not say who asks") }
        (service, terminal, folder) = (try text("service"), try text("tty"), try text("cwd"))

        guard let items = values["argv"]?.array, (1...64).contains(items.count) else {
            throw .malformed("it has no command")
        }
        let words = items.compactMap(\.string)
        guard words.count == items.count else { throw .malformed("its command is not text") }
        arguments = words

        guard let pairs = values["env"]?.members else { throw .malformed("its “env” is not an object") }
        environment = pairs.compactMap { pair in pair.value.string.map { Variable(name: pair.name, value: $0) } }
        let names = pairs.map(\.name)
        guard environment.count == pairs.count, names == Self.variables.filter(names.contains) else {
            throw .malformed("its “env” holds something else than the five variables")
        }
        // The module counts the two apart.
        for texts in [words, environment.map(\.value)] where texts.reduce(0, { $0 + $1.utf8.count }) > Self.longestText {
            throw .malformed("its command or its variables are too long")
        }

        switch values["truncated"] {
        case nil: isTruncated = false
        case .boolean(true): isTruncated = true
        default: throw .malformed("its “truncated” is not true")
        }
        (pane, parent) = (try text("pane"), try text("parent"))
        guard pane.isEmpty || pane.wholeMatch(of: /%[0-9]+/) != nil else { throw .malformed("its “pane” is not one") }
        process = values["pid"] == nil ? nil : try number("pid")
        self.bytes = bytes
        let hidden = texts.reduce(0) { $0 + VisibleText($1).hiddenCount }
        guard hidden <= Self.mostHidden else { throw .tooMuchHidden(hidden) }
    }

    /// Everything in it that its caller could write.
    private var texts: [String] { arguments + environment.map(\.value) + [folder, parent, terminal, user, host] }

    /// Whether the request is the one announced, from the Mac that it came
    /// over, for `sudo`. A signature counts on whichever Mac made the request,
    /// so one that was passed on by another has to stop here.
    /// - Parameter expected: the name this host was paired under.
    public func check(announcedAs announced: String, from expected: String?) throws(ApprovalRefusal) {
        guard id == announced else { throw .wrongID }
        guard service == "sudo" else { throw .otherService(service) }
        // Bytes: Swift calls two spellings of one accented letter equal.
        guard let expected, Array(host.utf8) == Array(expected.utf8) else {
            throw .otherHost(named: host, expected: expected)
        }
    }

    static func isID(_ text: String) -> Bool { isHex(text, count: 32) }

    private static func isHex(_ text: String, count: Int) -> Bool {
        text.utf8.count == count
            && text.utf8.allSatisfy {
                (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains($0)
            }
    }

    // MARK: What is signed

    /// The bytes a signature covers: the request's id, and the hash of the
    /// request as it arrived, its line end included.
    public var signedMessage: Data {
        let hash = SHA256.hash(data: bytes).map { byte in
            (byte < 16 ? "0" : "") + String(byte, radix: 16)
        }.joined()
        return Data("fleet-approve-v1\n\(id)\n\(hash)\napprove\n".utf8)
    }
}

/// What goes back to the Mac: one line, for `phone-access approvals respond`.
public struct ApprovalAnswer: Hashable, Sendable {
    public let id: String
    let line: String
    public let approves: Bool

    /// - Parameter signature: of `request.signedMessage`, ECDSA P-256 with
    ///   SHA-256, in X9.62 DER.
    public static func approve(_ request: ApprovalRequest, key: HostKeyFingerprint, signature: Data) -> Self {
        // Nothing in it needs an escape: hexadecimal, base64 and the fixed form
        // of a fingerprint.
        Self(
            id: request.id,
            line: #"{"v":1,"id":"\#(request.id)","decision":"approve","key":"\#(key)","sig":"\#(signature.base64EncodedString())"}"#,
            approves: true)
    }

    /// - Returns: `nil` when `id` is not one. A request that cannot be read can
    ///   still be denied.
    public static func deny(id: String) -> Self? {
        guard ApprovalRequest.isID(id) else { return nil }
        return Self(id: id, line: #"{"v":1,"id":"\#(id)","decision":"deny"}"#, approves: false)
    }
}

/// What the person asked has to know besides the command itself.
public enum ApprovalWarning: Hashable, Sendable {
    case truncated
    /// The option as written: it passes on variables that are not shown.
    case hiddenVariables(option: String)
    /// `sudo` has options in this command that the app does not know.
    case unknownOption(String)
    /// One is opened, or named as the command: then what it runs is typed
    /// later, or stands in a file or in words that no one reads here.
    case rootShell
    /// `sudo -e`: files are edited by the caller's editor, then written back.
    case editsFiles
    /// The first word is not `sudo`, but this, which its caller made up.
    case otherName(String)
    /// The command line itself sets these for the command.
    case assignments([String])
    case hiddenCharacters([Unicode.Scalar])
    case unusualCharacters([Unicode.Scalar])
    /// The names of the variables shown, also of those the Mac cut.
    case environment([String])
}

extension ApprovalRequest {
    /// Who the command runs as: `sudo`'s `-u`, else root.
    public var runsAs: String {
        switch SudoCommandLine(arguments).target {
        case .user(let name): name
        case .caller: user
        }
    }

    /// The group of `-g`, when there is one and no `-u`.
    public var runsInGroup: String? {
        if case .caller(let group) = SudoCommandLine(arguments).target { group } else { nil }
    }

    /// The program is a bare name, looked up in the `PATH` shown.
    public var isLookedUp: Bool {
        let line = SudoCommandLine(arguments)
        guard let index = line.commandIndex, !line.edits else { return false }
        return !arguments[index].utf8.contains(UInt8(ascii: "/"))
    }

    /// The files that are edited, where that is what `sudo` does instead of
    /// running a command. The Mac may have cut some.
    public var editedFiles: [String]? {
        let line = SudoCommandLine(arguments)
        guard line.edits else { return nil }
        return line.commandIndex.map { Array(arguments[$0...]) } ?? []
    }

    private static let shells: Set = ["sh", "bash", "zsh", "dash", "ksh", "fish", "csh", "tcsh", "su"]

    private var isShell: Bool {
        let line = SudoCommandLine(arguments)
        guard let index = line.commandIndex, !line.edits else { return false }
        // Without regard to case, as the Mac's file system finds them.
        let name = arguments[index].utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).last ?? [][...]
        return Self.shells.contains(String(decoding: name, as: UTF8.self).lowercased())
    }

    public var warnings: [ApprovalWarning] {
        var found: [ApprovalWarning] = []
        if isTruncated { found.append(.truncated) }
        let line = SudoCommandLine(arguments)
        if let option = line.keepsEnvironment { found.append(.hiddenVariables(option: option)) }
        if let option = line.unknown { found.append(.unknownOption(option)) }
        if let name = line.otherName { found.append(.otherName(name)) }
        if line.edits { found.append(.editsFiles) }
        if line.opensShell || isShell { found.append(.rootShell) }
        if !line.assigned.isEmpty { found.append(.assignments(line.assigned)) }
        var hidden: [Unicode.Scalar] = []
        var unusual: [Unicode.Scalar] = []
        var seen: Set<Unicode.Scalar> = []
        for text in texts {
            let visible = VisibleText(text)
            hidden += visible.hidden.filter { seen.insert($0).inserted }
            unusual += visible.unusual.filter { seen.insert($0).inserted }
        }
        if !hidden.isEmpty { found.append(.hiddenCharacters(hidden)) }
        if !unusual.isEmpty { found.append(.unusualCharacters(unusual)) }
        // One that is set and empty carries nothing, unless the Mac had no room
        // left for its value: it then sends an empty one.
        let set = environment.filter { !$0.value.isEmpty || isTruncated }.map(\.name)
        if !set.isEmpty { found.append(.environment(set)) }
        return found
    }
}
