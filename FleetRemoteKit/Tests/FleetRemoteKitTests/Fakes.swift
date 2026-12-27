import Foundation
import Synchronization

@testable import FleetRemoteKit

extension RemoteHost {
    static var example: RemoteHost {
        RemoteHost(
            name: "example-mac", user: "dev", addresses: [HostAddress(host: "192.0.2.10", network: .tailscale)],
            pinnedKeys: [HostKeyFingerprint(keyA)!])
    }
}

final class FakeConnection: SSHConnection {
    typealias Answer = @Sendable (String) async throws -> CommandResult
    private let state: Mutex<(answer: Answer, commands: [String], inputs: [[UInt8]?], closed: Bool)>

    init(answer: @escaping Answer) { state = Mutex((answer, [], [], false)) }

    var commands: [String] { state.withLock { $0.commands } }
    var inputs: [[UInt8]?] { state.withLock { $0.inputs } }
    var isClosed: Bool { state.withLock { $0.closed } }
    func replace(with other: FakeConnection) {
        let answer = other.state.withLock { $0.answer }
        state.withLock { $0.answer = answer }
    }

    func run(_ command: String, input: [UInt8]?) async throws -> CommandResult {
        let answer = state.withLock { state in
            state.commands.append(command)
            state.inputs.append(input)
            return state.answer
        }
        return try await answer(command)
    }
    func openTerminal(running command: String, size: TerminalSize) async throws -> any SSHTerminal {
        throw SSHFailure.requestRefused
    }
    func close() async { state.withLock { $0.closed = true } }
}

final class FakeConnector: SSHConnector {
    private let queue: Mutex<[FakeConnection]>
    init(_ connections: FakeConnection...) { queue = Mutex(connections) }

    func connect(host: String, port: Int, user: String, pinned: [HostKeyFingerprint]) async throws
        -> any SSHConnection
    {
        guard let next = queue.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) else {
            throw SSHFailure.unreachable("no more connections")
        }
        return next
    }
}

struct MemoryStorage: SecretStorage {
    final class Box: Sendable { let data = Mutex<Data?>(nil) }
    let box = Box()
    func read() throws -> Data? { box.data.withLock { $0 } }
    func write(_ data: Data) throws { box.data.withLock { $0 = data } }
    func delete() throws { box.data.withLock { $0 = nil } }
}
