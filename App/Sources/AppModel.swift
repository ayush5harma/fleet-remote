import FleetRemoteKit
import Foundation
import Observation
import OSLog

struct PaneRoute: Hashable {
    var host: RemoteHost.ID
    var pane: RemotePane.ID
    var source: SessionListing.Source
    var title: String

    // The title changes while an agent works; the pane it names does not.
    static func == (a: Self, b: Self) -> Bool { a.host == b.host && a.pane == b.pane }
    func hash(into hasher: inout Hasher) {
        hasher.combine(host)
        hasher.combine(pane)
    }
}

/// What the screens share: the hosts, this device's key and where the user is.
@MainActor @Observable
final class AppModel {
    private(set) var hosts: [HostModel] = []
    private(set) var key: Result<DeviceKey, any Error>
    private(set) var terminal: TerminalController?

    /// Where the user is, kept apart from either layout so that the place
    /// survives a window that changes between narrow and wide.
    var openHost: RemoteHost.ID?
    var openPane: PaneRoute? {
        didSet {
            guard openPane != oldValue else { return }
            terminal?.stop()
            terminal = openPane.flatMap { route in
                host(route.host).map { TerminalController(host: $0, route: route) }
            }
        }
    }

    enum Sheet: Hashable, Identifiable {
        case add, scan, key
        case approvals(RemoteHost.ID)
        /// A Mac's page, where there is no stack to put it on.
        case mac(RemoteHost.ID)
        var id: Self { self }
    }
    var sheet: Sheet?
    var pendingLink: PendingLink?
    var problem: String?

    struct PendingLink: Identifiable {
        let id = UUID()
        let link: PairingLink
    }

    let approvals = ApprovalCenter()

    /// The saved list, and the only way to change it.
    private(set) var book: HostBook
    @ObservationIgnored private let keyStore = DeviceKeyStore()

    init() {
        key = Result { [keyStore] in try keyStore.loadOrCreate() }
        book = HostBook(file: .applicationSupportDirectory.appending(path: "hosts.json"))
        approvals.expectedName = { [weak self] in self?.book.nameInApprovals(of: $0) }
        showBook()
        logKeyKind()
    }

    /// Where the key is kept depends on the device, and this is the only way to
    /// tell from a computer. The key itself, public half included, stays out.
    private func logKeyKind() {
        let log = Logger(subsystem: "io.github.ayush5harma.FleetRemote", category: "key")
        switch key {
        case .success(let key):
            log.notice("Device key ready, kept in the \(key.kind == .secureEnclaveP256 ? "Secure Enclave" : "keychain", privacy: .public)")
            DevelopmentLog.note("Public key: \(key.authorizedKeysLine)")
        case .failure:
            log.error("Device key could not be read or made")
        }
    }

    func host(_ id: RemoteHost.ID) -> HostModel? { hosts.first { $0.id == id } }

    /// Neither the key nor the list can be read while the device is locked,
    /// which can happen when iOS starts the app early. Asking again later is
    /// then enough.
    func reloadIfNeeded() {
        if case .failure = key { adopt(Result { try keyStore.loadOrCreate() }) }
        approvals.reloadIfNeeded()
        if book.readFailure != nil {
            book.readAgainIfNeeded()
            showBook()
        }
    }

    /// iOS cuts connections while the app is away, often without telling it.
    func checkConnections() {
        for host in hosts {
            host.askSoonIfUnreachable()
            Task { [client = host.client] in _ = await client?.checkAlive() }
        }
        terminal?.appReturned()
        approvals.appCame()
    }

    func appLeft() {
        terminal?.appLeft()
        approvals.appLeft()
    }

    func replaceKey() {
        adopt(Result { try keyStore.replace() })
    }

    private func adopt(_ key: Result<DeviceKey, any Error>) {
        self.key = key
        openPane = nil
        for host in hosts { host.use(host.host, key: key) }
    }

    // MARK: Hosts

    func open(link text: String) {
        do throws(PairingLink.Failure) {
            pendingLink = PendingLink(link: try PairingLink(parsing: text))
        } catch {
            problem = error.localizedDescription
        }
    }

    /// - Returns: whether it was kept.
    func accept(_ link: PairingLink, doubleChecked: Bool) -> Bool {
        change { openHost = try $0.accept(link, doubleChecked: doubleChecked) }
    }

    func add(_ host: RemoteHost) {
        if change({ try $0.add(host) }) { openHost = host.id }
    }

    func remove(_ id: RemoteHost.ID) {
        let client = host(id)
        guard change({ try $0.remove(id) }) else { return }
        if openPane?.host == id { openPane = nil }
        if openHost == id { openHost = nil }
        client?.stop()
        for agent in [true, false] { Setting.setInputMode(nil, on: id, agent: agent) }
        Setting.setListens(nil, to: id)
    }

    func trust(_ presented: PresentedHostKey, for id: RemoteHost.ID, doubleChecked: Bool) {
        change { try $0.trust(presented, for: id, doubleChecked: doubleChecked) }
    }

    func setAsideUnreadable() {
        change { try $0.setAsideUnreadable() }
    }

    /// The screens show only what was saved.
    @discardableResult
    private func change(_ body: (inout HostBook) throws -> Void) -> Bool {
        do {
            try body(&book)
        } catch {
            problem = "Nothing was changed. \(error.localizedDescription)"
            return false
        }
        showBook()
        return true
    }

    private func showBook() {
        hosts = book.hosts.map { new in
            guard let existing = host(new.id) else { return HostModel(host: new, key: key) }
            if existing.host != new { existing.use(new, key: key) }
            return existing
        }
        approvals.follow(hosts)
    }
}
