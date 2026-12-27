import Foundation

/// One host: finds a network that reaches it, keeps one SSH connection, and
/// answers the app's two questions, what runs there and how to attach to it.
public actor HostClient {
    public struct Link: Sendable {
        public let address: HostAddress
        let connection: any SSHConnection
    }

    public nonisolated let host: RemoteHost
    private let connector: any SSHConnector
    private let connectTimeout: Duration
    private let commandTimeout: Duration
    private let probeTimeout: Duration
    private var current: Link?
    private var connecting: Task<Link, any Error>?
    /// Learnt from the first listing, so that a host without `phone-access` is
    /// not asked for it again every few seconds.
    private var lacksPhoneAccess = false

    public init(
        host: RemoteHost, connector: any SSHConnector, connectTimeout: Duration = .seconds(8),
        commandTimeout: Duration = .seconds(10), probeTimeout: Duration = .seconds(4)
    ) {
        self.host = host
        self.connector = connector
        self.connectTimeout = connectTimeout
        self.commandTimeout = commandTimeout
        self.probeTimeout = probeTimeout
        // `phone-access` works on tmux's default socket only.
        lacksPhoneAccess = host.tmuxSocket?.isEmpty == false
    }

    public enum Failure: Error, Hashable, LocalizedError {
        case noTmux
        case listingFailed(String)
        case listingTooSlow
        case paneNotFound
        /// The connection failed while a message was on its way.
        case mayHaveArrived

        public var errorDescription: String? {
            switch self {
            case .noTmux: "tmux is not installed on this host, or not where the app looks for it."
            case .listingFailed(let detail): "The host could not list its sessions: \(detail)"
            case .listingTooSlow: "The host is connected but takes too long to list its sessions."
            case .paneNotFound: "tmux could not do that. The pane may be gone."
            case .mayHaveArrived: "The host did not confirm it. Look at the terminal before you send it again."
            }
        }
    }

    /// The network in use, once connected.
    public var network: NetworkKind? { current?.address.network }

    public func sessions() async throws -> SessionListing {
        if !lacksPhoneAccess {
            let result = try await run(HostContract.listWithPhoneAccess())
            if result.status == 0 { return try HostContract.decodeSessions(result.output) }
            // Any other status is a `phone-access` too old or too broken to list;
            // tmux still can, without the states.
            if result.status == HostContract.notFound { lacksPhoneAccess = true }
        }
        let result = try await run(HostContract.listWithTmux(socket: host.tmuxSocket))
        switch result.status {
        case 0: return HostContract.parseTmuxPanes(String(decoding: result.output, as: UTF8.self))
        case HostContract.notFound: throw Failure.noTmux
        default:
            if HostContract.meansNoServer(result.errorText) { return SessionListing(source: .tmux, panes: []) }
            throw Failure.listingFailed(
                String(result.errorText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)))
        }
    }

    /// - Parameter fullScreen: zoom the pane, unless its window is zoomed or has
    ///   only one. The host undoes that when the terminal ends.
    public func attach(
        to pane: RemotePane.ID, source: SessionListing.Source, fullScreen: Bool, size: TerminalSize
    ) async throws -> any SSHTerminal {
        guard RemotePane.isValidID(pane) else { throw SSHFailure.requestRefused }
        let command =
            switch source {
            case .phoneAccess: HostContract.attachWithPhoneAccess(pane, fullScreen: fullScreen)
            case .tmux: HostContract.attachWithTmux(pane, fullScreen: fullScreen, socket: host.tmuxSocket)
            }
        return try await withConnection { try await $0.openTerminal(running: command, size: size) }
    }

    /// On the terminal's connection, but beside it: never as keys typed into it.
    /// - Returns: the window as it is afterwards.
    public func control(_ control: PaneControl, pane: RemotePane.ID) async throws -> WindowPanes {
        guard RemotePane.isValidID(pane) else { throw SSHFailure.requestRefused }
        let result = try await run(HostContract.control(control, pane: pane, socket: host.tmuxSocket))
        guard result.status == 0, let window = HostContract.parseWindow(String(decoding: result.output, as: UTF8.self))
        else { throw Failure.paneNotFound }
        return window
    }

    /// Types a message into a pane, whatever is in front of the terminal, and
    /// presses Return.
    public func type(_ message: ComposedMessage, into pane: RemotePane.ID) async throws {
        guard RemotePane.isValidID(pane) else { throw SSHFailure.requestRefused }
        try await runOnce(
            HostContract.type(paste: message.isPaste, pane: pane, socket: host.tmuxSocket), input: Array(message.text.utf8))
    }

    public func press(_ reply: QuickReply, in pane: RemotePane.ID) async throws {
        guard RemotePane.isValidID(pane) else { throw SSHFailure.requestRefused }
        try await runOnce(HostContract.press(reply, pane: pane, socket: host.tmuxSocket))
    }

    /// Never tried again after a failure, unlike `run`: the host may have acted
    /// on it and only the answer was lost, and an agent would get it twice.
    private func runOnce(_ command: String, input: [UInt8]? = nil) async throws {
        guard let link = current else { throw SSHFailure.closed }
        let result: CommandResult
        do {
            result = try await withTimeout(commandTimeout) { try await link.connection.run(command, input: input) }
        } catch SSHFailure.requestRefused {
            throw SSHFailure.requestRefused
        } catch {
            throw Failure.mayHaveArrived
        }
        guard result.status == 0 else { throw Failure.paneNotFound }
    }

    /// Whether the connection still carries data. A phone that changed network
    /// or slept keeps a socket that looks open and leads nowhere. Closes a dead
    /// one, so that the next use connects again.
    public func checkAlive() async -> Bool {
        guard let link = current else { return false }
        return await answers(link)
    }

    private func answers(_ link: Link) async -> Bool {
        do {
            _ = try await withTimeout(probeTimeout) { try await link.connection.run(HostContract.probe) }
            return true
        } catch {
            await drop(link)
            return false
        }
    }

    public func disconnect() async {
        connecting?.cancel()
        connecting = nil
        if let link = current { await drop(link) }
    }

    private func run(_ command: String) async throws -> CommandResult {
        let limit = commandTimeout
        return try await withConnection { connection in
            try await withTimeout(limit) { try await connection.run(command) }
        }
    }

    /// Retries once on a fresh connection, because the usual reason for a
    /// failure on a kept connection is that it died while nobody was looking.
    private func withConnection<Value: Sendable>(
        _ body: @Sendable (any SSHConnection) async throws -> Value
    ) async throws -> Value {
        let reused = current != nil
        let link = try await connect()
        do {
            return try await body(link.connection)
        } catch let failure as SSHFailure where failure != .requestRefused && failure != .outputTooLarge {
            // The terminal shares this connection. A command that takes too long
            // must not end it, unless nothing else gets through either.
            if failure == .timedOut, await answers(link) { throw Failure.listingTooSlow }
            await drop(link)
            guard reused else { throw failure }
            return try await body(try await connect().connection)
        }
    }

    private func connect() async throws -> Link {
        if let current { return current }
        if let connecting { return try await connecting.value }
        let task = Task { [host, connector, connectTimeout] in
            let winner = try await AddressRace.run(host.addresses, timeout: connectTimeout) { address in
                try await connector.connect(
                    host: address.host, port: host.port, user: host.user, pinned: host.pinnedKeys)
            } discard: {
                await $0.close()
            }
            return Link(address: winner.address, connection: winner.connection)
        }
        connecting = task
        defer { if connecting == task { connecting = nil } }
        let link = try await task.value
        // disconnect() ran while this was connecting.
        guard connecting == task else {
            await link.connection.close()
            throw CancellationError()
        }
        current = link
        return link
    }

    private func drop(_ link: Link) async {
        // Another caller may have replaced it already.
        if let current, (current.connection as AnyObject) === (link.connection as AnyObject) { self.current = nil }
        await link.connection.close()
    }
}
