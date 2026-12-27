import Foundation

/// The list of hosts, kept as one JSON file. No secret is in it.
public struct HostStore: Sendable {
    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    public func load() throws -> [RemoteHost] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([RemoteHost].self, from: Data(contentsOf: file))
    }

    public func save(_ hosts: [RemoteHost]) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
            options.insert(.completeFileProtection)
        #endif
        try JSONEncoder().encode(hosts).write(to: file, options: options)
    }
}

extension [RemoteHost] {
    public enum PairingOutcome: Hashable, Sendable {
        case added(RemoteHost.ID)
        /// The same machine, recognised by its key: addresses were refreshed.
        case updated(RemoteHost.ID)
        /// A host at the same address has other keys. A link must never be able
        /// to replace a pin, so the user has to remove that host first.
        case conflicts(RemoteHost.ID)
    }

    /// What pairing would do, so the app can say it before doing it.
    public func pairingOutcome(for link: PairingLink) -> PairingOutcome? {
        if let same = first(where: { $0.user == link.user && !Set($0.pinnedKeys).isDisjoint(with: link.hostKeys) }) {
            return .updated(same.id)
        }
        let hosts = Set(link.addresses.map(\.host))
        if let other = first(where: {
            $0.port == link.port && !$0.pinnedKeys.isEmpty && $0.user == link.user
                && !hosts.isDisjoint(with: $0.addresses.map(\.host))
        }) {
            return .conflicts(other.id)
        }
        return nil
    }

    @discardableResult
    public mutating func apply(_ link: PairingLink) -> PairingOutcome {
        switch pairingOutcome(for: link) {
        case .updated(let id)?:
            if let index = firstIndex(where: { $0.id == id }) {
                self[index].name = link.name
                self[index].port = link.port
                self[index].addresses = link.addresses
                // Pins are left alone: one matching key proves it is the same
                // machine, not that the link may add keys to trust.
            }
            return .updated(id)
        case .conflicts(let id)?: return .conflicts(id)
        default:
            let host = link.makeHost()
            append(host)
            return .added(host.id)
        }
    }
}
