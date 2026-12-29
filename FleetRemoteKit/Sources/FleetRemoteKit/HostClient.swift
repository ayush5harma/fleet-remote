import Foundation
import Synchronization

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
        /// The pane no longer shows what was answered.
        case paneChanged

        public var errorDescription: String? {
            switch self {
            case .noTmux: "tmux is not installed on this Mac, or not where the app looks for it."
            case .listingFailed(let detail): "The Mac could not list its sessions: \(detail)"
            case .listingTooSlow: "The Mac is connected but takes too long to list its sessions."
            case .paneNotFound: "That could not be done. The pane may be gone."
            case .mayHaveArrived: "The Mac did not confirm it. Look at the terminal before you send it again."
            case .paneChanged: "The session moved on. Nothing was sent."
            }
        }
    }

    /// The network in use, once connected.
    public var network: NetworkKind? { current?.address.network }

    public func sessions() async throws -> SessionListing {
        await namingAgents(in: try await list())
    }

    /// Asks once more only when a pane runs Node or Python. Without an answer
    /// the list stands as it is: it lacks a logo, not a session.
    private func namingAgents(in listing: SessionListing) async -> SessionListing {
        let panes: [RemotePane] = listing.panes
        guard let link = current, panes.contains(where: { AgentBrand.isInterpreter($0.command) }) else { return listing }
        let command = HostContract.findAgents(socket: host.tmuxSocket)
        guard let result = try? await withTimeout(commandTimeout, operation: { try await link.connection.run(command) }), result.status == 0
        else { return listing }
        let agents = HostContract.parseAgents(String(decoding: result.output, as: UTF8.self))
        return SessionListing(
            source: listing.source, hostName: listing.hostName,
            panes: panes.map { pane in
                guard AgentBrand.isInterpreter(pane.command), let agent = agents[pane.id] else { return pane }
                return pane.running(agent)
            })
    }

    private func list() async throws -> SessionListing {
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

    /// What a pane shows now.
    public func screen(of pane: RemotePane.ID) async throws -> PaneScreen {
        guard RemotePane.isValidID(pane) else { throw SSHFailure.requestRefused }
        let result = try await run(HostContract.screen(pane: pane, socket: host.tmuxSocket))
        guard result.status == 0 else { throw Failure.paneNotFound }
        return PaneScreen(raw: Array(result.output))
    }

    /// One key for a pane that waits, only if it still shows `screen`.
    public func answer(_ reply: QuickReply, in pane: RemotePane.ID, showing screen: PaneScreen) async throws {
        guard RemotePane.isValidID(pane) else { throw SSHFailure.requestRefused }
        try await runOnce(HostContract.answer(reply, pane: pane, socket: host.tmuxSocket), input: screen.raw)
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
        switch result.status {
        case 0: return
        case HostContract.changed: throw Failure.paneChanged
        default: throw Failure.paneNotFound
        }
    }

    // MARK: Approving sudo

    public enum WatchFailure: Error, Hashable, Sendable, LocalizedError {
        /// This host knows nothing of asking phones.
        case notOffered
        /// It does, and its owner has not turned it on.
        case turnedOff
        /// Something else has the one place there is.
        case elsewhere
        /// The host does not have this device's key.
        case notEnrolled
        /// The first from a host that did ask phones, and the last from one that
        /// did have the key. A program there can say either, to make its owner
        /// enroll again.
        case noLongerOffered
        case keyGone
        case ended(String)
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case .notOffered: "This Mac cannot ask phones about sudo."
            case .turnedOff: "Phone approval is not turned on for this Mac."
            case .elsewhere: "Another device, or a program on the Mac, is listening. The Mac takes one at a time."
            case .notEnrolled: "This Mac does not have this device's key for approving."
            case .noLongerOffered: "This Mac asked phones about sudo before, and now does not answer as one that does."
            case .keyGone: "This Mac had this device's key and now says that it does not."
            case .ended(let detail): detail.isEmpty ? "The Mac stopped sending requests." : "The Mac stopped sending requests: \(detail)"
            case .unreadable(let reason): "The app does not understand this Mac: \(reason). Update the app or fleet."
            }
        }

        public var recoverySuggestion: String? {
            switch self {
            case .turnedOff: "At the Mac, set sc.features.phoneApproval = true in its fleet configuration and run nix-switch."
            case .elsewhere:
                "Close Fleet Remote on the other device, or turn off Listen for Requests for this Mac there. This device then takes over by itself. If you have no other device, find out what runs phone-access approvals watch on the Mac."
            case .notEnrolled: "Enroll it at the Mac with the steps on this page."
            case .noLongerOffered:
                "Look at the Mac before you approve or enroll anything: fleet may have been removed there, or its phone-access replaced. If you turned this off yourself, turn off Listen for Requests here too."
            case .keyGone:
                "If you did not remove it, do not enroll it again yet. At the Mac, in a root shell (sudo -i), run \(HostContract.lookAtApprovers). If the key is still there, something on the Mac is not telling this app the truth."
            case .notOffered, .ended, .unreadable: nil
            }
        }
    }

    public enum AnswerFailure: Error, Hashable, Sendable, LocalizedError {
        case refused(String)
        /// It came too late: the request had ended.
        case nobodyWaits
        /// The connection failed while the answer was on its way.
        case mayHaveArrived

        public var errorDescription: String? {
            switch self {
            case .refused(let detail): "The Mac did not take the answer: \(detail)"
            case .nobodyWaits: "The Mac did not take the answer: the request had ended."
            case .mayHaveArrived: "The Mac did not confirm the answer. Look at the terminal where sudo waits."
            }
        }
    }

    /// Who can approve on this host. `nil` when it has no such command.
    public func approvers() async throws -> [Approver]? {
        guard !lacksPhoneAccess else { return nil }
        let result = try await run(HostContract.listApprovers)
        switch result.status {
        case 0: return try Approver.list(from: result.output)
        case HostContract.notFound, 2: return nil
        default: throw WatchFailure.ended(HostContract.said(result.errorText))
        }
    }

    /// Whether `sudo` on this host asks phones at all, for a device that has no
    /// key yet. There is no command that only tells, so this is a watch whose
    /// input ends at once: it holds the one place to listen for less than a
    /// second.
    public func offersApprovals() async throws -> Bool {
        guard !lacksPhoneAccess else { return false }
        let limit = commandTimeout
        let result = try await withConnection { connection in
            try await withTimeout(limit) { try await connection.run(HostContract.watchApprovals(), input: []) }
        }
        if result.status == 0 { return true }
        switch HostContract.watchEnd(status: result.status, errorText: result.errorText) {
        case .elsewhere: return true
        case .notOffered: return false
        case let failure: throw failure
        }
    }

    /// Listens for requests until it is cancelled or fails; it never returns
    /// otherwise. The Mac takes this device for present for as long, and turns
    /// one away whose `key` it does not have.
    public func watchApprovals(
        key: HostKeyFingerprint, silence: Duration = .seconds(40), _ receive: @escaping @Sendable (ApprovalEvent) async -> Void
    ) async throws {
        guard !lacksPhoneAccess else { throw WatchFailure.notOffered }
        let limit = commandTimeout
        let watch = try await withConnection { connection in
            try await withTimeout(limit) { try await connection.start(HostContract.watchApprovals(key: key)) }
        }
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                defer { group.cancelAll() }
                let lastWord = LastWord()
                group.addTask {
                    var lines = LineReader(longest: ApprovalEvent.longestLine)
                    for try await bytes in watch.output {
                        for line in try lines.add(bytes) {
                            let event: ApprovalEvent?
                            do throws(ApprovalRefusal) { event = try ApprovalEvent(line: line) } catch {
                                throw WatchFailure.unreadable(error.localizedDescription)
                            }
                            lastWord.heard()
                            if let event { await receive(event) }
                            // A Mac says a handful of things a minute. One that
                            // never stops must not keep this device busy.
                            try await Task.sleep(for: .milliseconds(20))
                        }
                    }
                    try Task.checkCancellation()
                    throw HostContract.watchEnd(status: watch.exitStatus, errorText: watch.errorText)
                }
                // The connection of a phone that lost its network looks open for
                // a long time, and the Mac is asking nobody meanwhile.
                group.addTask {
                    while lastWord.age < silence { try await Task.sleep(for: .seconds(1)) }
                    throw SSHFailure.timedOut
                }
                try await group.next()
            }
        } catch {
            await watch.close()
            throw error
        }
    }

    /// Hands the answer over, once. Whether it counts is for the Mac's module to
    /// say, and it says so only to `sudo`.
    public func answer(_ answer: ApprovalAnswer) async throws {
        let link = try await connect()
        let result: CommandResult
        do {
            result = try await withTimeout(commandTimeout) {
                try await link.connection.run(HostContract.answerApproval, input: Array((answer.line + "\n").utf8))
            }
        } catch {
            throw AnswerFailure.mayHaveArrived
        }
        guard result.status == 0 else {
            throw HostContract.meansNobodyWaits(result.errorText)
                ? AnswerFailure.nobodyWaits : .refused(HostContract.said(result.errorText))
        }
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

/// When a host last said something. A class, because the compiler of Xcode 26
/// lets no two tasks share a `Mutex` by itself.
private final class LastWord: Sendable {
    private let time = Mutex(ContinuousClock.now)

    func heard() { time.withLock { $0 = .now } }

    var age: Duration { time.withLock { .now - $0 } }
}

/// Cuts a stream of bytes into lines.
struct LineReader {
    let longest: Int
    private var rest = Data()

    init(longest: Int) { self.longest = longest }

    mutating func add(_ bytes: [UInt8]) throws(HostClient.WatchFailure) -> [Data] {
        rest.append(contentsOf: bytes)
        var lines: [Data] = []
        while let end = rest.firstIndex(of: 0x0A) {
            lines.append(Data(rest[rest.startIndex..<end]))
            rest = Data(rest[rest.index(after: end)...])
        }
        guard rest.count <= longest, lines.allSatisfy({ $0.count <= longest }) else {
            throw .unreadable("a line is longer than any can be")
        }
        return lines
    }
}
