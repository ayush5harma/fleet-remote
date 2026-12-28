import Foundation

/// The panes of every Mac in one list: those that wait for the user, those at
/// work, and the rest.
public struct Inbox: Hashable, Sendable {
    /// One Mac, as far as it was heard from.
    public struct Source: Sendable {
        public var host: RemoteHost.ID
        public var name: String
        public var panes: [RemotePane]
        /// Whether it still answers. An old list says nothing about what waits
        /// now, so none of it is shown.
        public var isLive: Bool

        public init(host: RemoteHost.ID, name: String, panes: [RemotePane], isLive: Bool = true) {
            (self.host, self.name, self.panes, self.isLive) = (host, name, panes, isLive)
        }
    }

    public struct Item: Identifiable, Hashable, Sendable {
        public struct ID: Hashable, Sendable {
            public let host: RemoteHost.ID
            public let pane: RemotePane.ID

            public init(host: RemoteHost.ID, pane: RemotePane.ID) { (self.host, self.pane) = (host, pane) }
        }

        public let host: RemoteHost.ID
        public let hostName: String
        public let pane: RemotePane
        public var id: ID { ID(host: host, pane: pane.id) }
    }

    public let needsYou: [Item]
    public let working: [Item]
    /// Done, and what says nothing about itself.
    public let quiet: [Item]

    public init(_ sources: [Source]) {
        let items = sources.filter(\.isLive).flatMap { source in
            source.panes.map { Item(host: source.host, hostName: source.name, pane: $0) }
        }.sorted { a, b in
            if SessionListing.comesBefore(a.pane, b.pane) { return true }
            if SessionListing.comesBefore(b.pane, a.pane) { return false }
            return (a.hostName, a.host.uuidString) < (b.hostName, b.host.uuidString)
        }
        needsYou = items.filter { $0.pane.state == .needsYou }
        working = items.filter { $0.pane.state == .working }
        quiet = items.filter { $0.pane.state == .done || $0.pane.state == .unknown }
    }

    /// Who else waits, the one that has waited longest first: how long is told
    /// by when its window last printed something.
    public func waiting(besides shown: Item.ID) -> [Item] {
        needsYou.filter { $0.id != shown }.reversed()
    }

    /// The waiting panes in the order they were first seen in, the new ones last.
    /// A card with answers on it must not move under a finger because another
    /// session began to wait.
    public func needsYou(keeping order: [Item.ID]) -> [Item] {
        let kept = order.compactMap { id in needsYou.first { $0.id == id } }
        return kept + needsYou.filter { !order.contains($0.id) }
    }
}
