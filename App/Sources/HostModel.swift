import FleetRemoteKit
import Foundation
import Observation

/// One host as the screens see it.
@MainActor @Observable
final class HostModel: Identifiable {
    enum Problem: Equatable {
        case confirmKey(PresentedHostKey)
        case keyNotAccepted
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
            self.network = network
            problem = nil
        } catch {
            guard client === self.client, !Task.isCancelled else { return }
            network = nil
            problem =
                switch error {
                case SSHFailure.hostKeyUnknown(let key): .confirmKey(key)
                case SSHFailure.keyNotAccepted: .keyNotAccepted
                default: .other(error.localizedDescription)
                }
        }
    }

    /// Runs while a list is on screen; the view's task cancels it otherwise.
    func keepRefreshing() async {
        while !Task.isCancelled {
            await refresh()
            // Asking again cannot help until the user has done something, and
            // each try is a login attempt in the host's log.
            let pause: Duration =
                switch problem {
                case nil: .seconds(4)
                case .keyNotAccepted: .seconds(6)
                case .confirmKey: .seconds(60)
                case .other: .seconds(10)
                }
            try? await Task.sleep(for: pause)
        }
    }
}
