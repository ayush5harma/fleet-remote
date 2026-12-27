import FleetRemoteKit
import Foundation
import Observation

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

    enum Sheet: String, Identifiable {
        case add, key
        var id: Self { self }
    }
    var sheet: Sheet?
    var pendingLink: PendingLink?
    var problem: String?

    struct PendingLink: Identifiable {
        let id = UUID()
        let link: PairingLink
    }

    @ObservationIgnored private let store: HostStore
    @ObservationIgnored private let keyStore = DeviceKeyStore()

    init() {
        store = HostStore(file: .applicationSupportDirectory.appending(path: "hosts.json"))
        key = Result { [keyStore] in try keyStore.loadOrCreate() }
        do {
            hosts = try store.load().map { HostModel(host: $0, key: key) }
        } catch {
            problem = "The list of hosts could not be read: \(error.localizedDescription)"
        }
    }

    func host(_ id: RemoteHost.ID) -> HostModel? { hosts.first { $0.id == id } }

    /// Reading the key fails while the device is locked, which can happen when
    /// iOS starts the app early. Asking again later is then enough.
    func reloadKeyIfNeeded() {
        guard case .failure = key else { return }
        adopt(Result { try keyStore.loadOrCreate() })
    }

    /// iOS cuts connections while the app is away, often without telling it.
    func checkConnections() {
        for host in hosts { Task { [client = host.client] in _ = await client?.checkAlive() } }
        terminal?.checkConnection()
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

    func outcome(of link: PairingLink) -> [RemoteHost].PairingOutcome? {
        hosts.map(\.host).pairingOutcome(for: link)
    }

    func accept(_ link: PairingLink) {
        var list = hosts.map(\.host)
        switch list.apply(link) {
        case .added(let id):
            replaceHosts(with: list)
            openHost = id
        case .updated(let id):
            replaceHosts(with: list)
            openHost = id
        case .conflicts: break
        }
    }

    func add(_ host: RemoteHost) {
        replaceHosts(with: hosts.map(\.host) + [host])
        openHost = host.id
    }

    func remove(_ id: RemoteHost.ID) {
        if openPane?.host == id { openPane = nil }
        if openHost == id { openHost = nil }
        host(id)?.stop()
        replaceHosts(with: hosts.map(\.host).filter { $0.id != id })
    }

    func trust(_ presented: PresentedHostKey, for id: RemoteHost.ID) {
        var list = hosts.map(\.host)
        guard let index = list.firstIndex(where: { $0.id == id }), list[index].pinnedKeys.isEmpty else { return }
        list[index].pinnedKeys = [presented.fingerprint]
        replaceHosts(with: list)
    }

    private func replaceHosts(with list: [RemoteHost]) {
        do {
            try store.save(list)
        } catch {
            problem = "The list of hosts could not be saved: \(error.localizedDescription)"
        }
        hosts = list.map { new in
            guard let existing = host(new.id) else { return HostModel(host: new, key: key) }
            if existing.host != new { existing.use(new, key: key) }
            return existing
        }
    }
}
