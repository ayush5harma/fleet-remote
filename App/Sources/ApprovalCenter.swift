import FleetRemoteKit
import Foundation
import Observation
import UIKit

/// Listens to the Macs that ask before `sudo`, keeps what they ask, and sends
/// the answers. Only while the app is in front: a Mac that waits for a phone in
/// somebody's pocket makes `sudo` slow for nothing.
@MainActor @Observable
final class ApprovalCenter {
    enum Listening: Equatable {
        /// Not asked yet, or not connected.
        case unknown
        /// This host does not ask phones and never did. Nothing about it is shown.
        case notOffered
        /// It did, or has this device's key, and its owner turned it off there.
        case turnedOff
        /// The user turned it off here.
        case off
        case noKey
        /// The Mac does not have this device's key, so listening could only get
        /// in the way of a device whose key it has.
        case notEnrolled
        case starting
        case listening
        /// Something else has the place.
        case elsewhere
        /// It had this device's key and says now that it does not, or no longer
        /// answers as a Mac that asks phones.
        case doubtful(HostClient.WatchFailure)
        case failed(String)
    }

    /// Where the request on the screen stands.
    enum Step: Equatable {
        case deciding
        case asking
        case sending
        case sent(approved: Bool)
        /// `final` when there is nothing left to answer.
        case failed(String, final: Bool)
    }

    private(set) var key: Result<ApprovalKey?, any Error>
    private(set) var queue = ApprovalQueue()
    private(set) var step = Step.deciding
    private(set) var listening: [RemoteHost.ID: Listening] = [:]
    private(set) var approvers: [RemoteHost.ID: [Approver]] = [:]
    /// The hosts that said that they have this device's key, and those where the
    /// user compared it, each with that key's fingerprint. Kept, because what a
    /// host says today can come from a program there.
    private var enrolled = KeyPerHost("approvalKeyEnrolled")
    private var compared = KeyPerHost("approvalKeyCompared")

    /// The name a host's requests have to carry, which the saved list knows.
    @ObservationIgnored var expectedName: (RemoteHost.ID) -> String? = { _ in nil }

    @ObservationIgnored private let store = ApprovalKeyStore()
    @ObservationIgnored private var listeners: [RemoteHost.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private var hosts: [HostModel] = []
    @ObservationIgnored private var clocks: [RemoteHost.ID: MacClock] = [:]
    @ObservationIgnored private var answering: Task<Void, Never>?
    /// The request that `step` is about.
    @ObservationIgnored private var shown: ApprovalQueue.Item?
    @ObservationIgnored private var inFront = false
    @ObservationIgnored private lazy var window = ApprovalWindow(center: self)

    init() {
        key = Result { [store] in try store.load() }
    }

    // MARK: The key

    private var usableKey: ApprovalKey? { try? key.get() }

    /// Neither can be read while the device is locked.
    func reloadIfNeeded() {
        if case .failure = key { key = Result { try store.load() } }
    }

    func makeKey() throws {
        key = .success(try store.make())
        for host in hosts { restart(host) }
    }

    /// Uses the key once, because only that can tell whether it still works.
    func checkKey() async throws {
        guard let old = usableKey else { return }
        key = .success(try await store.check(old))
    }

    func isThisDevice(_ approver: Approver) -> Bool {
        approver.fingerprint != nil && approver.fingerprint == usableKey?.fingerprint
    }

    /// Whether the user has compared the key that the host has with this one.
    func isCompared(on host: RemoteHost.ID) -> Bool { compared.has(usableKey?.fingerprint, host) }

    func setCompared(on host: RemoteHost.ID) { compared[host] = usableKey?.fingerprint }

    /// What the host says about who can approve there.
    private func heard(_ list: [Approver], from host: RemoteHost.ID) {
        if approvers[host] != list { approvers[host] = list }
        if list.contains(where: isThisDevice) {
            enrolled[host] = usableKey?.fingerprint
        } else {
            // Should it come back, it need not be the same.
            compared[host] = nil
        }
    }

    // MARK: Listening

    /// Whether the host's page has anything to say.
    func isOffered(by host: RemoteHost.ID) -> Bool {
        switch listening[host] {
        case nil, .unknown, .notOffered: false
        default: true
        }
    }

    func follow(_ hosts: [HostModel]) {
        for gone in self.hosts where !hosts.contains(where: { $0.id == gone.id }) {
            stop(gone.id)
            listening[gone.id] = nil
            approvers[gone.id] = nil
            enrolled[gone.id] = nil
            compared[gone.id] = nil
        }
        self.hosts = hosts
        for host in hosts where listeners[host.id] == nil { restart(host) }
    }

    /// Face ID itself makes the app inactive and active again. Only one that was
    /// really away starts over.
    func appCame() {
        guard !inFront else { return }
        inFront = true
        for host in hosts { restart(host) }
    }

    /// The Mac has to hear of it, or it asks a phone that is not there until
    /// its own sshd notices.
    func appLeft() {
        guard inFront else { return }
        inFront = false
        answering?.cancel()
        let ending = Array(listeners.values)
        for host in hosts { stop(host.id) }
        // At once: iOS keeps a picture of what is on the screen now.
        window.vanish()
        guard !ending.isEmpty else { return }
        let time = BackgroundTime {}
        Task {
            for listener in ending { await listener.value }
            // The goodbye has to be on its way before iOS stops the app.
            try? await Task.sleep(for: .milliseconds(500))
            time.end()
        }
    }

    func setListens(_ listens: Bool, to host: HostModel) {
        Setting.setListens(listens, to: host.id)
        if listens { listening[host.id] = .starting }
        restart(host)
    }

    /// From a request itself: a program on the Mac can ask without end, and each
    /// takes the whole screen.
    func stopListening(to host: RemoteHost.ID) {
        answering?.cancel()
        if let host = hosts.first(where: { $0.id == host }) { setListens(false, to: host) }
    }

    /// Starts over, for a key that was made or enrolled meanwhile.
    func restart(_ host: HostModel) {
        let last = listeners[host.id]
        stop(host.id)
        guard inFront else { return }
        listeners[host.id] = Task { [weak self] in
            // The Mac has one place for a listener, and it may still be ours.
            await last?.value
            await self?.run(host)
        }
    }

    private func stop(_ host: RemoteHost.ID) {
        listeners[host]?.cancel()
        listeners[host] = nil
        clocks[host] = nil
        // What still waits comes again with the next watch.
        queue.forget(host)
        switch listening[host] {
        case .listening, .turnedOff, .elsewhere, .doubtful, .failed: listening[host] = .starting
        default: break
        }
        showQueue()
    }

    private func run(_ host: HostModel) async {
        var pace = RefreshPace()
        var refused: Int?
        var turnedAway = 0
        while !Task.isCancelled {
            // Joins a connection that is there and makes none of its own to a
            // host that never answered. One that refused is the user's to ask.
            guard let client = host.client, host.network != nil, refused != host.generation else {
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            do {
                return try await listen(to: host, over: client)
            } catch {
                guard !Task.isCancelled else { return }
                DevelopmentLog.note("Stopped listening for sudo: \(error)")
                if listening[host.id] == .listening { (pace, turnedAway) = (RefreshPace(), 0) }
                // Offered or not, a host never asked yet shows nothing.
                let hadTheKey = enrolled.has(usableKey?.fingerprint, host.id)
                let known = isOffered(by: host.id) || hadTheKey
                var pause = pace.next(after: error) ?? .seconds(60)
                switch error {
                case HostClient.WatchFailure.notOffered:
                    // Turned off here too, nobody waits for anything from it.
                    guard known, Setting.listens(to: host.id) else {
                        listening[host.id] = .notOffered
                        return
                    }
                    listening[host.id] = .doubtful(.noLongerOffered)
                    pause = .seconds(60)
                case HostClient.WatchFailure.turnedOff:
                    // A Mac that never asked this device is none of its business.
                    guard known else {
                        listening[host.id] = .notOffered
                        return
                    }
                    listening[host.id] = .turnedOff
                    pause = .seconds(60)
                case HostClient.WatchFailure.notEnrolled:
                    listening[host.id] = hadTheKey ? .doubtful(.keyGone) : .notEnrolled
                    return
                case HostClient.WatchFailure.elsewhere:
                    // The first time it can be this device's own last watch,
                    // which the Mac has not noticed the end of.
                    turnedAway += 1
                    listening[host.id] = turnedAway > 1 ? .elsewhere : .starting
                    pause = .seconds(turnedAway > 1 ? 20 : 3)
                case is HostClient.WatchFailure, is ApprovalRefusal:
                    listening[host.id] = known ? .failed(error.localizedDescription) : .unknown
                default: listening[host.id] = known ? .starting : .unknown
                }
                if (error as? SSHFailure)?.needsTheUser == true { refused = host.generation }
                try? await Task.sleep(for: pause)
            }
        }
    }

    /// Returns when nothing is left to do until something changes.
    private func listen(to host: HostModel, over client: HostClient) async throws {
        guard let approvers = try await client.approvers() else { throw HostClient.WatchFailure.notOffered }
        heard(approvers, from: host.id)
        guard Setting.listens(to: host.id) else {
            // It was offered when the user turned it off, and off means off:
            // not even the short watch that would tell whether it still is.
            listening[host.id] = .off
            return
        }
        guard let key = usableKey else {
            let offered = try await client.offersApprovals()
            try Task.checkCancellation()
            listening[host.id] = offered ? .noKey : .notOffered
            return
        }
        try await client.watchApprovals(key: key.fingerprint) { [weak self] event in await self?.heard(event, from: host) }
    }

    private func heard(_ event: ApprovalEvent, from host: HostModel) {
        // One that was stopped may still have a line on its way.
        guard listeners[host.id] != nil, !Task.isCancelled else { return }
        // Only a change: every write draws the views that read it again.
        if listening[host.id] != .listening { listening[host.id] = .listening }
        switch event {
        case .heartbeat(let time): clocks[host.id, default: MacClock()].heard(time)
        case .request(let id, let bytes):
            let isNew = queue.add(
                id: id, bytes: bytes, from: host.id, name: host.host.name, expected: expectedName(host.id),
                clock: clocks[host.id] ?? MacClock())
            DevelopmentLog.note("A sudo request came\(isNew ? "" : " again")")
            if isNew { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
            showQueue()
        }
    }

    /// Keeps the list on the host's page true while it is open.
    func refreshApprovers(of host: HostModel) async {
        guard let client = host.client, host.network != nil, let new = try? await client.approvers(), !Task.isCancelled
        else { return }
        heard(new, from: host.id)
        // Enrolled while the page was open, or no longer.
        let isEnrolled = new.contains(where: isThisDevice)
        if [.notEnrolled, .doubtful(.keyGone), .doubtful(.noLongerOffered)].contains(listening[host.id]), isEnrolled { restart(host) }
        if listening[host.id] == .listening, !isEnrolled { restart(host) }
    }

    // MARK: Answering

    private func showQueue() {
        if shown != queue.current {
            shown = queue.current
            step = .deciding
        }
        window.set(shown: queue.current != nil)
    }

    func approve(_ item: ApprovalQueue.Item) {
        guard isFree(for: item), case .success(let request) = item.content, let key = usableKey else { return }
        step = .asking
        // A question about something that is over would still be on the screen.
        let ending = Task {
            try await Task.sleep(until: item.deadline, clock: .continuous)
            guard queue.current == item, step == .asking else { return }
            answering?.cancel()
            step = .deciding
        }
        answering = Task {
            defer { ending.cancel() }
            do {
                // Nothing of the request: the caller chose its words.
                let signature = try await key.sign(request.signedMessage, reason: "Approve this one sudo on \(item.hostName)")
                try Task.checkCancellation()
                guard queue.current == item else { return }
                // The card says that it is over.
                guard !item.hasExpired() else { return step = .deciding }
                try await send(.approve(request, key: key.fingerprint, signature: signature), for: item)
            } catch {
                fail(error, item)
            }
        }
    }

    func deny(_ item: ApprovalQueue.Item) {
        guard isFree(for: item), let answer = ApprovalAnswer.deny(id: item.id.request) else { return }
        step = .sending
        answering = Task {
            do { try await send(answer, for: item) } catch { fail(error, item) }
        }
    }

    /// For one that is over.
    func close(_ item: ApprovalQueue.Item) {
        guard queue.current == item else { return }
        answering?.cancel()
        finish(item)
    }

    private func isFree(for item: ApprovalQueue.Item) -> Bool {
        guard queue.current == item, !item.hasExpired() else { return false }
        switch step {
        case .deciding, .failed(_, final: false): return true
        default: return false
        }
    }

    private func send(_ answer: ApprovalAnswer, for item: ApprovalQueue.Item) async throws {
        guard let client = hosts.first(where: { $0.id == item.id.host })?.client else { throw SSHFailure.closed }
        guard queue.current == item else { return }
        step = .sending
        try await client.answer(answer)
        guard queue.current == item else { return }
        step = .sent(approved: answer.approves)
        try? await Task.sleep(for: .milliseconds(answer.approves ? 1200 : 300))
        if queue.current == item { finish(item) }
    }

    private func fail(_ error: any Error, _ item: ApprovalQueue.Item) {
        // Another request may be on the screen, or none.
        guard !Task.isCancelled, queue.current == item else { return }
        let isFinal =
            switch error {
            case HostClient.AnswerFailure.refused, HostClient.AnswerFailure.mayHaveArrived: true
            default: false
            }
        step = .failed(error.localizedDescription, final: isFinal)
    }

    private func finish(_ item: ApprovalQueue.Item) {
        queue.finish(item.id)
        showQueue()
    }
}

/// A key's fingerprint for each host, kept between starts of the app.
private struct KeyPerHost {
    private let name: String
    private var values: [String: String]

    init(_ name: String) {
        self.name = name
        values = UserDefaults.standard.dictionary(forKey: name) as? [String: String] ?? [:]
    }

    subscript(host: RemoteHost.ID) -> HostKeyFingerprint? {
        get { values[host.uuidString].flatMap(HostKeyFingerprint.init) }
        set {
            guard values[host.uuidString] != newValue?.description else { return }
            values[host.uuidString] = newValue?.description
            UserDefaults.standard.set(values, forKey: name)
        }
    }

    func has(_ key: HostKeyFingerprint?, _ host: RemoteHost.ID) -> Bool { key != nil && self[host] == key }
}

extension Setting {
    private static func listensKey(_ host: RemoteHost.ID) -> String { "listensForSudo.\(host)" }

    /// On until the user turns it off: a Mac asks only the devices whose key
    /// its owner enrolled there by hand.
    static func listens(to host: RemoteHost.ID) -> Bool {
        UserDefaults.standard.object(forKey: listensKey(host)) as? Bool ?? true
    }
    static func setListens(_ listens: Bool?, to host: RemoteHost.ID) {
        UserDefaults.standard.set(listens, forKey: listensKey(host))
    }
}
