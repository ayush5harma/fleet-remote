import FleetRemoteKit
import Foundation
import Observation

/// One host as the screens see it.
@MainActor @Observable
final class HostModel: Identifiable {
    enum Problem: Equatable {
        case confirmKey(PresentedHostKey)
        case keyNotAccepted
        /// Only the user can change it.
        case refused(String)
        case other(String)
    }

    private(set) var host: RemoteHost
    private(set) var listing: SessionListing?
    private(set) var network: NetworkKind?
    private(set) var problem: Problem?
    private(set) var client: HostClient?
    /// Goes up whenever `client` starts over, so that a view's refresh loop
    /// starts over with it and does not sit out a pause meant for the old one.
    private(set) var generation = 0

    /// What the user is writing, for each pane: one that comes to the front
    /// must not get the words meant for another. Kept here, and in memory only,
    /// so that it is still there after a look at the list.
    var drafts: [RemotePane.ID: String] = [:]

    @ObservationIgnored private var pace = RefreshPace()
    @ObservationIgnored private var pause: Duration?
    @ObservationIgnored private var lastRefresh: ContinuousClock.Instant?

    nonisolated let id: RemoteHost.ID

    init(host: RemoteHost, key: Result<DeviceKey, any Error>) {
        id = host.id
        self.host = host
        use(host, key: key)
    }

    /// A client keeps the pins and addresses it was made with, so a change to
    /// either starts over with a new one.
    func use(_ host: RemoteHost, key: Result<DeviceKey, any Error>) {
        stop()
        generation += 1
        self.host = host
        problem = nil
        listing = nil
        network = nil
        pace = RefreshPace()
        switch key {
        case .success(let key): client = HostClient(host: host, connector: NIOSSHConnector(key: key))
        case .failure(let error): problem = .other(error.localizedDescription)
        }
    }

    func stop() {
        guard let client else { return }
        self.client = nil
        Task { await client.disconnect() }
    }

    func refresh() async {
        guard let client else { return }
        do {
            let listing = try await client.sessions()
            let network = await client.network
            // The host may have been edited while this was on its way.
            guard client === self.client, !Task.isCancelled else { return }
            if self.listing != listing { self.listing = listing }
            if self.network != network {
                DevelopmentLog.note("Listed \(listing.panes.count) panes over \(network.map(String.init(describing:)) ?? "no network")")
            }
            self.network = network
            problem = nil
            pause = pace.next(after: nil)
        } catch {
            guard client === self.client, !Task.isCancelled else { return }
            DevelopmentLog.note("Listing failed: \(error)")
            network = nil
            problem =
                switch error {
                case SSHFailure.hostKeyUnknown(let key): .confirmKey(key)
                case SSHFailure.keyNotAccepted: .keyNotAccepted
                case let failure as SSHFailure where failure.needsTheUser: .refused(failure.localizedDescription)
                default: .other(error.localizedDescription)
                }
            pause = pace.next(after: error)
        }
    }

    /// Whether the host said no, so that only `tryAgain` asks it again.
    var isStopped: Bool { pace.isStopped }

    /// Runs while a list or a terminal of this host is on screen; the view's
    /// task cancels it otherwise.
    func keepRefreshing() async {
        while !Task.isCancelled, !pace.isStopped {
            // On iPad both are there, and one question answers both.
            if let lastRefresh, problem == nil, listing != nil, .now - lastRefresh < .seconds(3) {
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            lastRefresh = .now
            await refresh()
            guard let pause else { return }
            try? await Task.sleep(for: pause)
        }
    }

    /// The user's word: starts over, whatever the pace was.
    func tryAgain() {
        pace = RefreshPace()
        problem = nil
        generation += 1
    }

    /// A pause can have grown to a minute while the network was away.
    func askSoonIfUnreachable() {
        if case .other = problem { generation += 1 }
    }
}
