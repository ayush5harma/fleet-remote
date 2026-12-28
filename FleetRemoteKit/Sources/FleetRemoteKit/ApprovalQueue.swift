import Foundation

/// The requests of every Mac that wait, which of them is open, and how far each
/// has got.
public struct ApprovalQueue: Sendable {
    public struct Item: Hashable, Sendable, Identifiable {
        public struct ID: Hashable, Sendable {
            public let host: RemoteHost.ID
            public let request: String

            public init(host: RemoteHost.ID, request: String) { (self.host, self.request) = (host, request) }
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

    /// Where the answer to one request stands.
    public enum Step: Hashable, Sendable {
        case deciding
        /// For a face or a finger. Nothing has left this device yet.
        case asking
        case sending
        case sent(approved: Bool)
        /// `final` when there is nothing left to answer.
        case failed(String, final: Bool)
        /// The Mac no longer waits for an answer.
        case withdrawn
    }

    /// As many as the module lets wait for one user. More than that is somebody
    /// else talking.
    static let mostPerHost = 8
    /// One that comes and goes frees its place at once. No person asks this
    /// often, and each one interrupts.
    static let mostPerMinute = 20
    /// One that cannot be read does not say when it ends: as long as the module
    /// waits at most.
    static let longestWait = Duration.seconds(120)
    /// What one Mac says about requests that did not come.
    private static let mostAskers = 32

    /// The soonest to end first.
    public private(set) var items: [Item] = []
    private var openID: Item.ID?
    private var steps: [Item.ID: Step] = [:]
    private var withdrawn: Set<Item.ID> = []
    private var askers: [Item.ID: Asker] = [:]
    /// Answered ones stay on the Mac for a moment, and a watch that starts anew
    /// brings them again.
    private var answered: [Item.ID: ContinuousClock.Instant] = [:]
    /// How many approvals of each left this device without the Mac refusing
    /// them. Kept when a request goes, because it can come again.
    private var approvalsSent: [Item.ID: Int] = [:]
    /// The Mac says that it did not take an approval of these.
    private var approvalsRefused: Set<Item.ID> = []
    /// When each came first.
    private var arrivals: [Item.ID: ContinuousClock.Instant] = [:]

    public init() {}

    /// The one that is read: it stays until it is dealt with or the user opens
    /// another, so that nothing changes under a finger.
    public var current: Item? { items.first { $0.id == openID } }

    /// Which place the open one has among those that still wait, and how many
    /// they are. `nil` when it is not one of them.
    public func place(at now: ContinuousClock.Instant = .now) -> (number: Int, of: Int)? {
        let waiting = waiting(at: now)
        return waiting.firstIndex { $0.id == openID }.map { ($0 + 1, waiting.count) }
    }

    public func waiting(at now: ContinuousClock.Instant = .now) -> [Item] {
        items.filter { !$0.hasExpired(at: now) && step(of: $0.id) != .withdrawn }
    }

    public func asker(of id: Item.ID) -> Asker? { askers[id] }

    // MARK: From the Mac

    /// Never opens one while another is open.
    /// - Returns: whether it is new.
    @discardableResult
    public mutating func add(
        id: String, bytes: Data, from host: RemoteHost.ID, name: String, expected: String?, clock: MacClock,
        now: ContinuousClock.Instant = .now
    ) -> Bool {
        let key = Item.ID(host: host, request: id)
        answered = answered.filter { $0.value > now }
        // Nobody reads these, and they take the places of others.
        for item in items where item.id != openID && item.hasExpired(at: now) { drop(item.id) }
        arrivals = arrivals.filter { now < $0.value + .seconds(60) }
        guard answered[key] == nil, !items.contains(where: { $0.id == key }),
            items.filter({ $0.id.host == host }).count < Self.mostPerHost,
            // One that a new watch brings again is none more.
            arrivals[key] != nil || arrivals.keys.filter({ $0.host == host }).count < Self.mostPerMinute
        else { return false }
        if arrivals[key] == nil { arrivals[key] = now }
        var content: Result<ApprovalRequest, ApprovalRefusal>
        var deadline = now + Self.longestWait
        do throws(ApprovalRefusal) {
            let request = try ApprovalRequest(bytes: bytes)
            content = .success(request)
            deadline = clock.deadline(for: request.expires, now: now)
            try request.check(announcedAs: id, from: expected)
        } catch {
            content = .failure(error)
        }
        let item = Item(id: key, hostName: name, content: content, deadline: deadline)
        items.insert(item, at: items.firstIndex { $0.deadline > deadline } ?? items.endIndex)
        if openID == nil { openID = key }
        return true
    }

    /// It can come before the request or after it. The first word counts: one
    /// that changes while the user reads would be of no help.
    public mutating func add(_ asker: Asker, about id: Item.ID) {
        guard !asker.isEmpty, askers[id] == nil else { return }
        if askers.keys.filter({ $0.host == id.host }).count >= Self.mostAskers {
            askers = askers.filter { key, _ in key.host != id.host || items.contains { $0.id == key } }
        }
        askers[id] = asker
    }

    /// The Mac says that nothing waits for this answer any more. That is no news
    /// about an answer that is on its way or was given: only its own result is.
    /// - Returns: whether a question for a face or finger has to go away.
    public mutating func withdraw(_ id: Item.ID, now: ContinuousClock.Instant = .now) -> Bool {
        guard let item = items.first(where: { $0.id == id }) else { return false }
        withdrawn.insert(id)
        let step = step(of: id)
        switch step {
        // The Mac says it of these too, a moment after the card did.
        case .deciding where id == openID && item.hasExpired(at: now): return false
        case .deciding, .asking, .failed(_, final: false): break
        case .sending, .sent, .failed(_, final: true), .withdrawn: return false
        }
        if id == openID { steps[id] = .withdrawn } else { drop(id) }
        return step == .asking
    }

    /// The Mac is no longer listened to.
    public mutating func forget(_ host: RemoteHost.ID) {
        for item in items where item.id.host == host { drop(item.id) }
        askers = askers.filter { $0.key.host != host }
        openNext(now: .now)
    }

    // MARK: From the user

    public mutating func open(_ id: Item.ID) {
        if items.contains(where: { $0.id == id }) { openID = id }
    }

    /// The user dealt with one, or has seen that it is over. The next one that
    /// waits opens; those that ended meanwhile go.
    public mutating func finish(_ id: Item.ID, now: ContinuousClock.Instant = .now) {
        guard items.contains(where: { $0.id == id }) else { return }
        answered[id] = now + .seconds(180)
        drop(id)
        for item in items where item.hasExpired(at: now) { drop(item.id) }
        openNext(now: now)
    }

    private mutating func drop(_ id: Item.ID) {
        items.removeAll { $0.id == id }
        steps[id] = nil
        withdrawn.remove(id)
        askers[id] = nil
    }

    private mutating func openNext(now: ContinuousClock.Instant) {
        if current == nil { openID = waiting(at: now).first?.id }
    }

    // MARK: The answer

    public func step(of id: Item.ID) -> Step { steps[id] ?? .deciding }

    public mutating func set(_ step: Step, for id: Item.ID) {
        guard items.contains(where: { $0.id == id }) else { return }
        // Not sent, and there is no one left to send it to.
        if case .failed(_, final: false) = step, withdrawn.contains(id) {
            steps[id] = .withdrawn
        } else {
            steps[id] = step
        }
    }

    /// What became of this device's approvals of one request.
    public enum Outcome: Hashable, Sendable {
        case noneSent
        /// By the Mac's word, which a program there can fake.
        case refused
        /// One may have counted.
        case unconfirmed
    }

    public func outcome(of id: Item.ID) -> Outcome {
        approvalsSent[id, default: 0] > 0 ? .unconfirmed : approvalsRefused.contains(id) ? .refused : .noneSent
    }

    public mutating func approvalLeft(_ id: Item.ID) { approvalsSent[id, default: 0] += 1 }

    /// The one that just left did not arrive, or the Mac says that it did not
    /// take it. An earlier one may still have counted.
    public mutating func approvalFailed(_ id: Item.ID, refusedByMac: Bool) {
        approvalsSent[id, default: 1] -= 1
        if refusedByMac { approvalsRefused.insert(id) }
    }
}
