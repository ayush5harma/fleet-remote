import Foundation
import NIOCore
import NIOSSH
import NIOTransportServices
import Network
import Synchronization

/// SSH over Network.framework with swift-nio-ssh.
public struct NIOSSHConnector: SSHConnector {
    private let key: DeviceKey

    public init(key: DeviceKey) {
        self.key = key
    }

    public func connect(host: String, port: Int, user: String, pinned: [HostKeyFingerprint]) async throws
        -> any SSHConnection
    {
        let ready = OneShot<Void>()
        let socket = SocketBox()
        let key = key

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        // A phone that leaves a network gets no farewell from TCP. These notice
        // a dead peer in about 25 seconds instead of two hours.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3

        let bootstrap = NIOTSConnectionBootstrap(group: NIOTSEventLoopGroup.singleton)
            .tcpOptions(tcp)
            // Network.framework would rather wait for conditions to improve than
            // report "refused" or "no route". The user should hear it now.
            .channelOption(NIOTSChannelOptions.waitForActivity, value: false)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    var configuration = SSHClientConfiguration(
                        userAuthDelegate: DeviceKeyAuthentication(user: user, key: key, ready: ready),
                        serverAuthDelegate: PinnedHostKey(pinned: pinned, ready: ready))
                    // A channel's window is 64 packets, and the window is what
                    // can still arrive once this side stops reading: 2 MB.
                    configuration.maximumPacketSize = 32_768
                    let ssh = NIOSSHHandler(
                        role: .client(configuration),
                        allocator: channel.allocator, inboundChildChannelInitializer: nil)
                    try channel.pipeline.syncOperations.addHandlers([ssh, ConnectionObserver(ready: ready)])
                }.map { socket.set(channel) }
            }

        return try await withTaskCancellationHandler {
            bootstrap.connect(host: host, port: port).whenFailure { ready.resolve(.failure(SSHFailure(connecting: $0))) }
            do {
                try await ready.value()
                guard let channel = socket.channel else { throw SSHFailure.closed }
                return NIOSSHConnection(channel: channel)
            } catch {
                socket.close()
                throw error
            }
        } onCancel: {
            ready.resolve(.failure(CancellationError()))
            socket.close()
        }
    }
}

/// Holds the socket while it is being opened, so that a cancelled attempt can
/// close it even if it appears afterwards.
private final class SocketBox: Sendable {
    private let state = Mutex<(channel: (any Channel)?, closed: Bool)>((nil, false))

    var channel: (any Channel)? { state.withLock { $0.closed ? nil : $0.channel } }

    func set(_ channel: any Channel) {
        let closed = state.withLock { state in
            state.channel = channel
            return state.closed
        }
        if closed { channel.close(promise: nil) }
    }

    func close() {
        let channel = state.withLock { state in
            state.closed = true
            return state.channel
        }
        channel?.close(promise: nil)
    }
}

/// A value that several callbacks may try to deliver; the first one counts.
final class OneShot<Value: Sendable>: Sendable {
    private enum State {
        case empty
        case waiting(CheckedContinuation<Value, any Error>)
        case resolved(Result<Value, any Error>)
    }

    private let state = Mutex(State.empty)

    /// - Returns: whether this result was the first.
    @discardableResult
    func resolve(_ result: Result<Value, any Error>) -> Bool {
        let (first, waiter) = state.withLock { state -> (Bool, CheckedContinuation<Value, any Error>?) in
            switch state {
            case .resolved: return (false, nil)
            case .empty:
                state = .resolved(result)
                return (true, nil)
            case .waiting(let continuation):
                state = .resolved(result)
                return (true, continuation)
            }
        }
        waiter?.resume(with: result)
        return first
    }

    /// For one caller.
    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let result = state.withLock { state -> Result<Value, any Error>? in
                if case .resolved(let result) = state { return result }
                state = .waiting(continuation)
                return nil
            }
            if let result { continuation.resume(with: result) }
        }
    }
}

private final class PinnedHostKey: NIOSSHClientServerAuthenticationDelegate, Sendable {
    private let pinned: [HostKeyFingerprint]
    private let ready: OneShot<Void>

    init(pinned: [HostKeyFingerprint], ready: OneShot<Void>) {
        self.pinned = pinned
        self.ready = ready
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let failure: SSHFailure
        if let presented = PresentedHostKey(openSSH: String(openSSHPublicKey: hostKey)) {
            switch HostKeyPin.check(presented, against: pinned) {
            case .trusted: return validationCompletePromise.succeed(())
            // Refused as well: the user confirms the key first, and only then does
            // this device say who it is.
            case .unknown(let key): failure = .hostKeyUnknown(key)
            case .changed(let key, let pinned): failure = .hostKeyChanged(presented: key, pinned: pinned)
            }
        } else {
            failure = .protocolFailure("unreadable host key")
        }
        ready.resolve(.failure(failure))
        validationCompletePromise.fail(failure)
    }
}

private final class DeviceKeyAuthentication: NIOSSHClientUserAuthenticationDelegate, Sendable {
    private let user: String
    private let key: DeviceKey
    private let ready: OneShot<Void>
    private let offered = Mutex(false)

    init(user: String, key: DeviceKey, ready: OneShot<Void>) {
        self.user = user
        self.key = key
        self.ready = ready
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        // Being asked a second time means the key was turned down. There is
        // nothing else to offer: the app never handles passwords.
        let first = offered.withLock { offered in
            defer { offered = true }
            return !offered
        }
        guard first, availableMethods.contains(.publicKey) else {
            ready.resolve(.failure(SSHFailure.keyNotAccepted))
            return nextChallengePromise.fail(SSHFailure.keyNotAccepted)
        }
        nextChallengePromise.succeed(
            NIOSSHUserAuthenticationOffer(
                username: user, serviceName: "", offer: .privateKey(.init(privateKey: key.nioKey))))
    }
}

private final class ConnectionObserver: ChannelInboundHandler, Sendable {
    typealias InboundIn = Any
    private let ready: OneShot<Void>

    init(ready: OneShot<Void>) {
        self.ready = ready
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if event is UserAuthSuccessEvent { ready.resolve(.success(())) }
        context.fireUserInboundEventTriggered(event)
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        ready.resolve(.failure(SSHFailure(running: error)))
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        ready.resolve(.failure(SSHFailure.closed))
        context.fireChannelInactive()
    }
}

extension SSHFailure {
    fileprivate init(connecting error: any Error) {
        if error is ChannelError { self = .timedOut; return }
        guard let error = error as? NWError else { self = .unreachable("\(error)"); return }
        switch error {
        case .posix(.ECONNREFUSED): self = .refused
        case .posix(.ETIMEDOUT): self = .timedOut
        case .posix(let code): self = .unreachable(String(cString: strerror(code.rawValue)))
        case .dns: self = .unreachable("its name could not be looked up")
        default: self = .unreachable(error.localizedDescription)
        }
    }

    fileprivate init(running error: any Error) {
        switch error {
        case let failure as SSHFailure: self = failure
        case let error as NIOSSHError where error.type == .keyExchangeNegotiationFailure: self = .noCommonAlgorithms
        case let error as NIOSSHError where error.type == .tcpShutdown || error.type == .creatingChannelAfterClosure:
            self = .closed
        case let error as NIOSSHError: self = .protocolFailure("\(error.type)")
        case let error as NWError: self = .init(connecting: error)
        default: self = .closed
        }
    }
}

// MARK: - Connection

private final class NIOSSHConnection: SSHConnection {
    /// A list of sessions is a few kilobytes. The limit only keeps a confused
    /// host from filling the phone's memory.
    static let maximumOutput = 4 * 1024 * 1024

    private let channel: any Channel

    init(channel: any Channel) {
        self.channel = channel
    }

    func run(_ command: String, input: [UInt8]?) async throws -> CommandResult {
        let session = try await openSession(terminal: nil, command: command)
        return try await withTaskCancellationHandler {
            // A command that ended without reading it says more by its status
            // than the failed write does.
            if let input { try? await session.sendAll(input) }
            var output = Data()
            for try await bytes in session.output {
                output.append(contentsOf: bytes)
                if output.count > Self.maximumOutput {
                    await session.close()
                    throw SSHFailure.outputTooLarge
                }
            }
            try Task.checkCancellation()
            guard let status = session.exitStatus else { throw SSHFailure.closed }
            return CommandResult(status: status, output: output, errorText: session.errorText)
        } onCancel: {
            session.closeSoon()
        }
    }

    func openTerminal(running command: String, size: TerminalSize) async throws -> any SSHTerminal {
        try await openSession(terminal: size, command: command)
    }

    func start(_ command: String) async throws -> any SSHProcess {
        try await openSession(terminal: nil, command: command)
    }

    func close() async {
        try? await channel.close()
    }

    private func openSession(terminal: TerminalSize?, command: String) async throws -> NIOSSHSession {
        guard channel.isActive else { throw SSHFailure.closed }
        let events = SessionEvents()
        let opened = channel.eventLoop.makePromise(of: (any Channel).self)
        // A host that went silent never answers, and the limits on a command
        // work by cancelling it, so this wait has to end when it is cancelled.
        let ready = OneShot<any Channel>()
        opened.futureResult.whenComplete { result in
            if !ready.resolve(result), case .success(let late) = result { late.close(promise: nil) }
        }
        channel.eventLoop.execute { [channel] in
            do {
                let ssh = try channel.pipeline.syncOperations.handler(type: NIOSSHHandler.self)
                ssh.createChannel(opened, channelType: .session) { child, _ in
                    child.eventLoop.makeCompletedFuture {
                        try child.pipeline.syncOperations.addHandler(SessionHandler(events: events))
                    }.flatMap {
                        // sshd ends the output before it sends the exit status;
                        // without this the channel would close in between.
                        child.setOption(ChannelOptions.allowRemoteHalfClosure, value: true)
                    }
                }
            } catch {
                opened.fail(error)
            }
        }
        let child: any Channel
        do {
            child = try await withTaskCancellationHandler { try await ready.value() } onCancel: {
                ready.resolve(.failure(CancellationError()))
            }
        } catch { throw error is CancellationError ? error : SSHFailure(running: error) }

        let session = NIOSSHSession(channel: child, events: events)
        do {
            return try await withTaskCancellationHandler {
                if let terminal {
                    try await events.request(
                        SSHChannelRequestEvent.PseudoTerminalRequest(
                            wantReply: true, term: "xterm-256color", terminalCharacterWidth: terminal.columns,
                            terminalRowHeight: terminal.rows, terminalPixelWidth: 0, terminalPixelHeight: 0,
                            terminalModes: SSHTerminalModes([:])), on: child)
                }
                try await events.request(
                    SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), on: child)
                return session
            } onCancel: {
                events.finish(CancellationError())
                session.closeSoon()
            }
        } catch {
            session.closeSoon()
            throw error is CancellationError ? error : SSHFailure(running: error)
        }
    }
}

/// What the event loop learns about a session, for tasks to read.
private final class SessionEvents: Sendable {
    private struct State {
        var replies: [OneShot<Void>] = []
        var exitStatus: Int?
        var errorText = Data()
        var finished = false
        /// Bytes that arrived and nobody has read yet.
        var unread = 0
        var paused = false
    }
    private static let mostUnread = 1024 * 1024

    private let state = Mutex(State())
    let output: AsyncThrowingStream<[UInt8], any Error>
    private let sink: AsyncThrowingStream<[UInt8], any Error>.Continuation

    init() {
        // The queue has no limit of its own: `received` stops the channel, so
        // that the program on the host waits and nothing is lost.
        (output, sink) = AsyncThrowingStream.makeStream()
    }

    var exitStatus: Int? { state.withLock { $0.exitStatus } }
    var errorText: String { state.withLock { String(decoding: $0.errorText, as: UTF8.self) } }

    /// Sends a channel request and waits for the server's yes or no. Replies
    /// carry no name, only their order.
    func request(_ event: any Sendable, on channel: any Channel) async throws {
        let reply = OneShot<Void>()
        let finished = state.withLock { state in
            if !state.finished { state.replies.append(reply) }
            return state.finished
        }
        if finished { throw SSHFailure.closed }
        channel.triggerUserOutboundEvent(event).whenFailure { reply.resolve(.failure($0)) }
        try await reply.value()
    }

    func reply(accepted: Bool) {
        let reply = state.withLock { $0.replies.isEmpty ? nil : $0.replies.removeFirst() }
        reply?.resolve(accepted ? .success(()) : .failure(SSHFailure.requestRefused))
    }

    /// - Returns: whether to stop reading from the channel.
    func received(_ bytes: [UInt8]) -> Bool {
        sink.yield(bytes)
        return state.withLock { state in
            state.unread += bytes.count
            guard !state.paused, state.unread > Self.mostUnread else { return false }
            state.paused = true
            return true
        }
    }

    /// - Returns: whether to start reading from the channel again.
    func consumed(_ count: Int) -> Bool {
        state.withLock { state in
            state.unread -= count
            guard state.paused, state.unread < Self.mostUnread / 2 else { return false }
            state.paused = false
            return true
        }
    }

    func receivedError(_ bytes: [UInt8]) {
        state.withLock { if $0.errorText.count < 16_384 { $0.errorText.append(contentsOf: bytes) } }
    }

    func exited(_ status: Int) { state.withLock { $0.exitStatus = status } }

    func finish(_ error: (any Error)?) {
        let (replies, exited) = state.withLock { state in
            defer {
                state.finished = true
                state.replies = []
            }
            return (state.replies, state.exitStatus != nil)
        }
        for reply in replies { reply.resolve(.failure(error ?? SSHFailure.closed)) }
        exited ? sink.finish() : sink.finish(throwing: error ?? SSHFailure.closed)
    }
}

private final class SessionHandler: ChannelInboundHandler, Sendable {
    typealias InboundIn = SSHChannelData
    private let events: SessionEvents

    init(events: SessionEvents) {
        self.events = events
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let data = unwrapInboundIn(data)
        guard case .byteBuffer(let buffer) = data.data else { return }
        let bytes = Array(buffer.readableBytesView)
        if data.type == .stdErr {
            events.receivedError(bytes)
        } else if events.received(bytes) {
            _ = context.channel.setOption(ChannelOptions.autoRead, value: false)
        }
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        switch event {
        case is ChannelSuccessEvent: events.reply(accepted: true)
        case is ChannelFailureEvent: events.reply(accepted: false)
        case let exit as SSHChannelRequestEvent.ExitStatus: events.exited(exit.exitStatus)
        // Killed by a signal: ended all the same, with the shell's convention.
        case is SSHChannelRequestEvent.ExitSignal: events.exited(128)
        default: context.fireUserInboundEventTriggered(event)
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        events.finish(SSHFailure(running: error))
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        events.finish(nil)
        context.fireChannelInactive()
    }
}

private final class NIOSSHSession: SSHTerminal {
    private let channel: any Channel
    private let events: SessionEvents

    init(channel: any Channel, events: SessionEvents) {
        self.channel = channel
        self.events = events
    }

    var output: TerminalOutput {
        TerminalOutput(stream: events.output) { [channel, events] count in
            guard events.consumed(count) else { return }
            channel.eventLoop.execute {
                _ = channel.setOption(ChannelOptions.autoRead, value: true)
                channel.read()
            }
        }
    }
    var exitStatus: Int? { events.exitStatus }
    var errorText: String { events.errorText }

    func send(_ bytes: [UInt8]) async throws {
        guard channel.isActive else { throw SSHFailure.closed }
        let data = SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: bytes)))
        do { try await channel.writeAndFlush(data) } catch { throw SSHFailure(running: error) }
    }

    /// And nothing after it, which the command sees as the end of its input.
    func sendAll(_ bytes: [UInt8]) async throws {
        try await send(bytes)
        try await channel.close(mode: .output)
    }

    func resize(to size: TerminalSize) async throws {
        guard channel.isActive else { throw SSHFailure.closed }
        do {
            try await channel.triggerUserOutboundEvent(
                SSHChannelRequestEvent.WindowChangeRequest(
                    terminalCharacterWidth: size.columns, terminalRowHeight: size.rows, terminalPixelWidth: 0,
                    terminalPixelHeight: 0))
        } catch { throw SSHFailure(running: error) }
    }

    func close() async { try? await channel.close() }

    func closeSoon() { channel.close(promise: nil) }
}
