import Foundation

/// The saved hosts and every decision that changes whom the app trusts. A
/// change counts only once it is on disk, and nothing is written over a list
/// that could not be read: that would lose every pin, and with them the
/// difference between a host and an impostor.
public struct HostBook: Sendable {
    public enum ReadFailure: Hashable, Sendable {
        /// Usually because the device is still locked. Reading later may work.
        case unavailable
        /// The file is there and is not a list of hosts.
        case damaged
    }

    public enum Refusal: Error, Hashable, LocalizedError {
        case listNotRead
        case conflict(String)
        case needsSecondConfirmation
        case alreadyPinned

        public var errorDescription: String? {
            switch self {
            case .listNotRead:
                "Your saved Macs could not be read, so nothing was changed. Unlock this device, open the app again and retry."
            case .conflict(let name): "\(name) is already saved at this address with a different key."
            case .needsSecondConfirmation: "This needs to be confirmed a second time."
            case .alreadyPinned: "This Mac already has a trusted key."
            }
        }
    }

    public private(set) var hosts: [RemoteHost] = []
    public private(set) var readFailure: ReadFailure?
    /// Saved entries this version cannot read. They stay in the file.
    public var unreadableEntries: Int { unreadable.count }

    private var unreadable: [Data] = []
    private let store: HostStore

    public init(file: URL) {
        store = HostStore(file: file)
        read()
    }

    public mutating func readAgainIfNeeded() {
        if readFailure != nil { read() }
    }

    private mutating func read() {
        do throws(HostStore.ReadFailure) {
            let contents = try store.load()
            (hosts, unreadable, readFailure) = (contents.hosts, contents.unreadable, nil)
        } catch {
            readFailure = error == .damaged ? .damaged : .unavailable
        }
    }

    // MARK: Changes

    public mutating func add(_ host: RemoteHost) throws { try save(hosts + [host]) }

    public mutating func remove(_ id: RemoteHost.ID) throws { try save(hosts.filter { $0.id != id }) }

    /// Keeps what a pairing link offers. The review is made again here, so that
    /// what was agreed to is what happens.
    /// - Parameter doubleChecked: the user confirmed a second time what
    ///   `PairingReview.needsSecondConfirmation` asks about.
    @discardableResult
    public mutating func accept(_ link: PairingLink, doubleChecked: Bool) throws -> RemoteHost.ID {
        guard readFailure == nil else { throw Refusal.listNotRead }
        let review = review(link)
        if case .conflict(let saved) = review.outcome { throw Refusal.conflict(saved.name) }
        if review.needsSecondConfirmation, !doubleChecked { throw Refusal.needsSecondConfirmation }
        // A network's label on an address that is not in it would vouch for it.
        let addresses = link.addresses.map {
            $0.isInItsNetwork ? $0 : HostAddress(host: $0.host, network: .other("other"))
        }
        if case .update(let saved) = review.outcome {
            var list = hosts
            guard let index = list.firstIndex(where: { $0.id == saved.id }) else { throw Refusal.listNotRead }
            // The name stays the user's, and one matching key proves it is the
            // same machine, not that the link may add keys to trust.
            list[index].port = link.port
            list[index].addresses = addresses
            // Requests to approve carry the host's own name. A link must not
            // give a host the name of another one, whose requests it could then
            // pass on as its own.
            if !hosts.contains(where: { $0.id != saved.id && $0.ownName == link.name }) {
                list[index].pairedName = link.name
            }
            try save(list)
            return saved.id
        }
        let host = RemoteHost(
            name: freeName(link.name), user: link.user, port: link.port, addresses: addresses, pinnedKeys: link.hostKeys,
            pairedName: link.name)
        try add(host)
        return host.id
    }

    /// The name that a request to approve from this host has to carry. `nil`
    /// when another machine here goes by the same one: a signature for one would
    /// count on the other, and nothing shown would tell them apart.
    public func nameInApprovals(of id: RemoteHost.ID) -> String? {
        guard let host = hosts.first(where: { $0.id == id }) else { return nil }
        let shared = hosts.contains {
            // All keys: a link can list a stranger's own beside one of another
            // machine, whose keys are public.
            $0.id != id && $0.ownName == host.ownName && Set($0.pinnedKeys) != Set(host.pinnedKeys)
        }
        return shared ? nil : host.ownName
    }

    /// Two hosts with one name could not be told apart in the list.
    private func freeName(_ name: String) -> String {
        guard !namesakes(of: name).isEmpty else { return name }
        return (2...).lazy.map { "\(name) (\($0))" }.first { namesakes(of: $0).isEmpty }!
    }

    /// Pins the key a host showed on its first connection.
    /// - Parameter doubleChecked: needed when `firstContact` contradicts a
    ///   saved host.
    public mutating func trust(_ presented: PresentedHostKey, for id: RemoteHost.ID, doubleChecked: Bool) throws {
        guard readFailure == nil, let index = hosts.firstIndex(where: { $0.id == id }) else { throw Refusal.listNotRead }
        guard hosts[index].pinnedKeys.isEmpty else { throw Refusal.alreadyPinned }
        if case .contradicts = firstContact(presented, for: id), !doubleChecked { throw Refusal.needsSecondConfirmation }
        var list = hosts
        list[index].pinnedKeys = [presented.fingerprint]
        try save(list)
    }

    /// For a damaged list, or entries that cannot be read: starts from what can
    /// be read and keeps a copy of the file as it was.
    public mutating func setAsideUnreadable() throws {
        guard readFailure != .unavailable else { throw Refusal.listNotRead }
        try store.copyAside()
        try store.save(HostStore.Contents(hosts: hosts))
        (unreadable, readFailure) = ([], nil)
    }

    private mutating func save(_ list: [RemoteHost]) throws {
        guard readFailure == nil else { throw Refusal.listNotRead }
        try store.save(HostStore.Contents(hosts: list, unreadable: unreadable))
        hosts = list
    }
}

extension RemoteHost {
    fileprivate var ownName: String { pairedName ?? name }
}
