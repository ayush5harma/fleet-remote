import Foundation

public struct TerminalSize: Hashable, Sendable {
    public var columns: Int
    public var rows: Int

    public init(columns: Int, rows: Int) {
        // A view reports zero while it is laid out, and a zero-sized terminal
        // makes tmux draw nothing.
        self.columns = max(columns, 2)
        self.rows = max(rows, 2)
    }
}

public struct CommandResult: Hashable, Sendable {
    public var status: Int
    public var output: Data
    public var errorText: String

    public init(status: Int, output: Data, errorText: String = "") {
        self.status = status
        self.output = output
        self.errorText = errorText
    }
}

/// Why a connection or a command did not work, in words the user can act on.
public enum SSHFailure: Error, Hashable, Sendable, LocalizedError {
    case unreachable(String)
    case refused
    case timedOut
    case hostKeyUnknown(PresentedHostKey)
    case hostKeyChanged(presented: PresentedHostKey, pinned: [HostKeyFingerprint])
    case keyNotAccepted
    case closed
    case noCommonAlgorithms
    case protocolFailure(String)
    case requestRefused
    case outputTooLarge

    public var errorDescription: String? {
        switch self {
        case .unreachable(let detail):
            "The host could not be reached (\(detail)). Check that this device and the host are on the same private network."
        case .refused:
            "The host answered but refused the connection. Check that Remote Login (sshd) is on and the port is right."
        case .timedOut:
            "The host did not answer in time. Check that it is awake and that the private network is connected on both devices."
        case .hostKeyUnknown(let key):
            "This host is new. Its key is \(key.fingerprint)."
        case .hostKeyChanged(let presented, _):
            "The host's key is not the one this app trusts, so nothing was sent to it. It presented \(presented.fingerprint). If you reinstalled the host, remove it here and pair again; otherwise something else is answering at this address."
        case .keyNotAccepted:
            "The host does not accept this device's key yet. Add the public key on the host, then try again."
        case .closed: "The connection was closed."
        case .noCommonAlgorithms:
            "The host and this app share no encryption method. The app needs an Ed25519 or ECDSA host key and AES-GCM."
        case .protocolFailure(let detail): "The SSH connection failed (\(detail))."
        case .requestRefused: "The host refused to open a terminal or run a command."
        case .outputTooLarge: "The host sent more data than a list of sessions can be."
        }
    }

    /// Trying again by itself would only repeat the refusal, and every refusal
    /// counts against this device at the host.
    public var needsTheUser: Bool {
        switch self {
        case .hostKeyChanged, .hostKeyUnknown, .keyNotAccepted, .requestRefused, .noCommonAlgorithms: true
        default: false
        }
    }

    /// When every address failed, the failure that says most about why: one
    /// that reached a server beats one that did not.
    var weight: Int {
        switch self {
        case .hostKeyChanged: 9
        case .hostKeyUnknown: 8
        case .keyNotAccepted: 7
        case .noCommonAlgorithms, .requestRefused, .outputTooLarge: 6
        case .protocolFailure: 5
        case .closed: 4
        case .refused: 3
        case .timedOut: 2
        case .unreachable: 1
        }
    }
}

/// Opens authenticated connections. The app talks to this, not to NIO, so the
/// SSH library can be replaced and the rest can be tested without a network.
public protocol SSHConnector: Sendable {
    /// Returns only once the host key was checked against `pinned` and the
    /// device's key was accepted. Must stop promptly when cancelled.
    func connect(host: String, port: Int, user: String, pinned: [HostKeyFingerprint]) async throws -> any SSHConnection
}

public protocol SSHConnection: Sendable {
    /// - Parameter input: what the command reads, which then ends.
    func run(_ command: String, input: [UInt8]?) async throws -> CommandResult
    func openTerminal(running command: String, size: TerminalSize) async throws -> any SSHTerminal
    /// A command without a terminal that goes on until it is closed. Its input
    /// stays open for as long, and that is all it can learn from it.
    func start(_ command: String) async throws -> any SSHProcess
    func close() async
}

extension SSHConnection {
    func run(_ command: String) async throws -> CommandResult { try await run(command, input: nil) }
}

/// What a terminal prints. Taking a chunk is what lets the host send more.
public struct TerminalOutput: AsyncSequence, Sendable {
    public typealias Element = [UInt8]
    public typealias Failure = any Error
    let stream: AsyncThrowingStream<[UInt8], any Error>
    let consumed: @Sendable (Int) -> Void

    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(base: stream.makeAsyncIterator(), consumed: consumed)
    }

    public struct AsyncIterator: AsyncIteratorProtocol {
        var base: AsyncThrowingStream<[UInt8], any Error>.Iterator
        let consumed: @Sendable (Int) -> Void

        public mutating func next() async throws -> [UInt8]? {
            try await next(isolation: nil)
        }
        public mutating func next(isolation actor: isolated (any Actor)?) async throws -> [UInt8]? {
            guard let bytes = try await base.next(isolation: actor) else { return nil }
            consumed(bytes.count)
            return bytes
        }
    }
}

public protocol SSHProcess: Sendable {
    /// One consumer. Ends when the command exits; throws when the connection
    /// was lost while it ran, which is what tells a detach from a drop.
    var output: TerminalOutput { get }
    /// `nil` until the command has exited.
    var exitStatus: Int? { get }
    /// The beginning of what it wrote to standard error.
    var errorText: String { get }
    func close() async
}

public protocol SSHTerminal: SSHProcess {
    func send(_ bytes: [UInt8]) async throws
    func resize(to size: TerminalSize) async throws
}
