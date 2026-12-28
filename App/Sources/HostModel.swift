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

    /// What each waiting pane shows, in memory only.
    private(set) var screens: [RemotePane.ID: PaneScreen] = [:]
    /// What the last answer from the list came to, in a few words.
    private(set) var notes: [RemotePane.ID: String] = [:]
    /// Panes with an answer on its way.
    private(set) var answering: Set<RemotePane.ID> = []
    /// The screen each answer was given to, which is not offered a second one.
    private var answered: [RemotePane.ID: [UInt8]] = [:]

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
        (screens, notes, answered) = ([:], [:], [:])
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

    // MARK: Answering from the list

    /// Whether this screen is still to be answered.
    func isOpenToAnswer(_ pane: RemotePane.ID) -> Bool {
        guard let screen = screens[pane], screen.isWhole else { return false }
        return !answering.contains(pane) && answered[pane] != screen.raw
    }

    /// Reads the panes that wait, and forgets the others.
    func readScreens() async {
        let panes = problem == nil ? waiting.map(\.id) : []
        for pane in screens.keys where !panes.contains(pane) { forget(pane) }
        for pane in panes {
            guard let client, !Task.isCancelled else { return }
            let screen = try? await client.screen(of: pane)
            guard client === self.client, !Task.isCancelled else { return }
            show(screen, in: pane)
        }
    }

    /// One key, once, and only if the pane still shows what the user sees here.
    func answer(_ reply: QuickReply, in pane: RemotePane.ID) async {
        guard let client, let screen = screens[pane], isOpenToAnswer(pane) else { return }
        answering.insert(pane)
        defer { answering.remove(pane) }
        do {
            try await client.answer(reply, in: pane, showing: screen)
            answered[pane] = screen.raw
            notes[pane] = "Sent \(reply == .escape ? "esc" : reply.rawValue)"
        } catch HostClient.Failure.paneChanged {
            notes[pane] = HostClient.Failure.paneChanged.localizedDescription
            show(try? await client.screen(of: pane), in: pane, keepingNote: true)
        } catch HostClient.Failure.mayHaveArrived {
            answered[pane] = screen.raw
            notes[pane] = HostClient.Failure.mayHaveArrived.localizedDescription
        } catch {
            notes[pane] = "Not sent. \(error.localizedDescription)"
        }
        await refresh()
    }

    private func show(_ screen: PaneScreen?, in pane: RemotePane.ID, keepingNote: Bool = false) {
        guard let screen else { return forget(pane) }
        guard screens[pane] != screen else { return }
        screens[pane] = screen
        // A new question has neither an answer nor a word about one.
        if !keepingNote, answered[pane] != screen.raw { (notes[pane], answered[pane]) = (nil, nil) }
    }

    private func forget(_ pane: RemotePane.ID) {
        (screens[pane], notes[pane], answered[pane]) = (nil, nil, nil)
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
