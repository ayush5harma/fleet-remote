import Foundation

/// What `phone-access approvals watch --json` says, one line at a time.
public enum ApprovalEvent: Hashable, Sendable {
    /// Seconds since 1970 by the Mac's clock.
    case heartbeat(Int64)
    /// The bytes are the request exactly as it is on the Mac, not yet read.
    case request(id: String, bytes: Data)
    /// Nothing waits for an answer to this one any more. It can only take a
    /// request away.
    case gone(id: String)
    /// What the session behind a request calls itself. No signature covers it.
    case about(id: String, Asker)

    /// The largest request in base64, and what stands around it.
    static let longestLine = ApprovalRequest.largest / 3 * 4 + 256

    /// - Returns: `nil` for a kind of line that this version does not know,
    ///   which a newer Mac may send for a newer app.
    init?(line: Data) throws(ApprovalRefusal) {
        let document: StrictJSON.Value
        do throws(StrictJSON.Malformed) { document = try StrictJSON.parse(line) } catch { throw .malformed(error.reason) }
        guard let members = document.members, let first = members.first else {
            throw .malformed("it is neither a request nor a sign of life")
        }
        let names = members.map(\.name)
        switch first.name {
        case "heartbeat" where names.count == 1:
            guard let time = first.value.integer else { throw .malformed("the time is not a number") }
            self = .heartbeat(time)
        case "id" where names == ["id", "request"]:
            guard let id = first.value.string, ApprovalRequest.isID(id) else { throw .malformed("its “id” is not one") }
            guard let text = members[1].value.string, let bytes = Data(base64Encoded: text) else {
                throw .malformed("it is not base64")
            }
            self = .request(id: id, bytes: bytes)
        // Neither of these two decides anything, so what is odd about one is no
        // reason to stop listening.
        case "gone":
            guard let id = first.value.string, ApprovalRequest.isID(id) else { return nil }
            self = .gone(id: id)
        case "about":
            guard let id = first.value.string, ApprovalRequest.isID(id) else { return nil }
            self = .about(id: id, Asker(members))
        default:
            // A request that this app misreads must not pass for a line that it
            // need not know.
            guard Set(names).isDisjoint(with: ["heartbeat", "id", "request"]) else {
                throw .malformed("it is neither a request nor a sign of life")
            }
            return nil
        }
    }
}

/// Who asks, by its own account: the names that the Mac found for the session,
/// and what that session said the command is for. A help to find it, and no
/// proof: any program of the same user could have written them.
public struct Asker: Hashable, Sendable {
    /// "Claude Code"
    public let tool: String
    public let session: String
    /// Session, window and pane as tmux counts them, such as "2:1.3".
    public let pane: String
    public let title: String
    /// The session's own words about the command.
    public let why: String

    public init(tool: String = "", session: String = "", pane: String = "", title: String = "", why: String = "") {
        (self.tool, self.session, self.pane, self.title, self.why) = (tool, session, pane, title, why)
    }

    /// What is missing, or is no text, is empty.
    init(_ members: [StrictJSON.Member]) {
        func text(_ name: String) -> String {
            let whole = members.first { $0.name == name }?.value.string ?? ""
            // The Mac sends 200 bytes at most. Longer ones would only keep this
            // app busy, and the cut shows.
            let start = whole.unicodeScalars.prefix(Self.longest)
            return start.endIndex == whole.unicodeScalars.endIndex ? whole : String(start) + "…"
        }
        self.init(tool: text("tool"), session: text("session"), pane: text("pane"), title: text("title"), why: text("why"))
    }
    static let longest = 600

    public var isEmpty: Bool { self == Asker() }

    /// The words for its name, those of the app apart from its own. Empty when
    /// it has none.
    public var name: [Part] {
        switch (tool.isEmpty, session.isEmpty, title.isEmpty) {
        case (false, false, _): [.its(tool), .app(", session "), .its(session)]
        case (true, false, _): [.app("Session "), .its(session)]
        case (false, true, false): [.its(tool), .app(", "), .its(title)]
        case (false, true, true): [.its(tool)]
        case (true, true, false): [.its(title)]
        case (true, true, true): []
        }
    }

    public enum Part: Hashable, Sendable {
        case app(String)
        case its(String)
    }
}

/// A key that may approve on a Mac, from `phone-access approver list --json`.
public struct Approver: Hashable, Sendable, Identifiable {
    public let name: String
    /// `nil` for an entry there that is no key.
    public let fingerprint: HostKeyFingerprint?
    public let added: Date?
    public var id: String { name }

    /// A name that fleet gives. The Mac says it, and the app puts it into a
    /// command that its user types in a root shell.
    public var hasPlainName: Bool { name.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,40}/) != nil }

    /// Room for a few hundred. A person looks through this list.
    private static let longestList = 65_536

    static func list(from data: Data) throws(ApprovalRefusal) -> [Approver] {
        guard data.count <= longestList else { throw .malformed("the list of approvers is too long") }
        let document: StrictJSON.Value
        do throws(StrictJSON.Malformed) { document = try StrictJSON.parse(data) } catch { throw .malformed(error.reason) }
        guard let items = document.array else { throw .malformed("it is not a list") }
        var approvers: [Approver] = []
        for item in items {
            let members = item.members ?? []
            func value(_ name: String) -> StrictJSON.Value? { members.first { $0.name == name }?.value }
            guard let name = value("name")?.string, let fingerprint = value("fingerprint") else {
                throw .malformed("an entry has no name or fingerprint")
            }
            var key: HostKeyFingerprint?
            if fingerprint != .null {
                key = fingerprint.string.flatMap(HostKeyFingerprint.init)
                guard key != nil else { throw .malformed("an entry has a fingerprint that is not one") }
            }
            let added = value("added")?.integer.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
            approvers.append(Approver(name: name, fingerprint: key, added: added))
        }
        return approvers
    }
}

/// The Mac's clock as its heartbeats tell it. The Mac decides when a request
/// has expired, and the two clocks need not agree.
public struct MacClock: Sendable {
    private var beat: (time: Int64, at: ContinuousClock.Instant)?

    public init() {}

    public mutating func heard(_ time: Int64, at now: ContinuousClock.Instant = .now) { beat = (time, now) }

    /// When a request ends, by this device's own steady clock. A second early,
    /// because heartbeats are cut to whole seconds.
    public func deadline(for expires: Int64, now: ContinuousClock.Instant = .now, today: Date = .now) -> ContinuousClock.Instant {
        let (time, at) = beat ?? (Int64(today.timeIntervalSince1970), now)
        // A nonsense time must not overflow the clock.
        return at + .seconds(min(max(expires - time, 0), 86_400) - 1)
    }
}
