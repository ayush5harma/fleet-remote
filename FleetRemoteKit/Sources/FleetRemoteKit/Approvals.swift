import Foundation

/// What `phone-access approvals watch --json` says, one line at a time.
public enum ApprovalEvent: Hashable, Sendable {
    /// Seconds since 1970 by the Mac's clock.
    case heartbeat(Int64)
    /// The bytes are the request exactly as it is on the Mac, not yet read.
    case request(id: String, bytes: Data)

    /// The largest request in base64, and what stands around it.
    static let longestLine = ApprovalRequest.largest / 3 * 4 + 256

    init(line: Data) throws(ApprovalRefusal) {
        let document: StrictJSON.Value
        do throws(StrictJSON.Malformed) { document = try StrictJSON.parse(line) } catch { throw .malformed(error.reason) }
        let members = document.members ?? []
        switch members.map(\.name) {
        case ["heartbeat"]:
            guard let time = members[0].value.integer else { throw .malformed("the time is not a number") }
            self = .heartbeat(time)
        case ["id", "request"]:
            guard let id = members[0].value.string, ApprovalRequest.isID(id) else { throw .malformed("its “id” is not one") }
            guard let text = members[1].value.string, let bytes = Data(base64Encoded: text) else {
                throw .malformed("it is not base64")
            }
            self = .request(id: id, bytes: bytes)
        default: throw .malformed("it is neither a request nor a sign of life")
        }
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

/// The requests of every Mac, in the order they came.
public struct ApprovalQueue: Sendable {
    public struct Item: Hashable, Sendable, Identifiable {
        public struct ID: Hashable, Sendable {
            public let host: RemoteHost.ID
            public let request: String
        }

        public let id: ID
        public let hostName: String
        /// The request, or why it is not one to approve.
        public let content: Result<ApprovalRequest, ApprovalRefusal>
        public let deadline: ContinuousClock.Instant

        public func hasExpired(at now: ContinuousClock.Instant = .now) -> Bool { now >= deadline }

        public func secondsLeft(at now: ContinuousClock.Instant = .now) -> Int {
            max(Int((deadline - now).components.seconds), 0)
        }
    }

    /// The module keeps four at most for one user. More than that is somebody
    /// else talking.
    static let mostPerHost = 8

    public private(set) var items: [Item] = []
    /// Answered ones stay on the Mac for a moment, and a watch that starts anew
    /// brings them again.
    private var answered: [Item.ID: ContinuousClock.Instant] = [:]

    public init() {}

    /// The one to show: it stays until it is dealt with, so that nothing
    /// changes under a finger.
    public var current: Item? { items.first }

    public func waitingBehindCurrent(at now: ContinuousClock.Instant = .now) -> Int {
        items.dropFirst().filter { !$0.hasExpired(at: now) }.count
    }

    /// - Returns: whether it is new.
    @discardableResult
    public mutating func add(
        id: String, bytes: Data, from host: RemoteHost.ID, name: String, expected: String?, clock: MacClock,
        now: ContinuousClock.Instant = .now
    ) -> Bool {
        let key = Item.ID(host: host, request: id)
        answered = answered.filter { $0.value > now }
        guard answered[key] == nil, !items.contains(where: { $0.id == key }),
            items.filter({ $0.id.host == host }).count < Self.mostPerHost
        else { return false }
        var content: Result<ApprovalRequest, ApprovalRefusal>
        // What cannot be read has no end of its own: as long as a sudo waits.
        var deadline = now + .seconds(60)
        do throws(ApprovalRefusal) {
            let request = try ApprovalRequest(bytes: bytes)
            content = .success(request)
            deadline = clock.deadline(for: request.expires, now: now)
            try request.check(announcedAs: id, from: expected)
        } catch {
            content = .failure(error)
        }
        items.append(Item(id: key, hostName: name, content: content, deadline: deadline))
        return true
    }

    /// The user dealt with one, or has seen that it is over. Those still
    /// waiting come before any that expired behind it.
    public mutating func finish(_ id: Item.ID, now: ContinuousClock.Instant = .now) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        answered[id] = now + .seconds(180)
        items.remove(at: index)
        items = items.filter { !$0.hasExpired(at: now) } + items.filter { $0.hasExpired(at: now) }
    }

    /// The Mac is no longer listened to.
    public mutating func forget(_ host: RemoteHost.ID) { items.removeAll { $0.id.host == host } }
}
