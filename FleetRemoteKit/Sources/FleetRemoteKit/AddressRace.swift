import Foundation

/// Tries every address of a host at once and keeps the first that works. The
/// phone cannot know which network is up, and trying them in turn would cost a
/// full timeout for each one that is not.
public enum AddressRace {
    public struct Winner<Connection: Sendable>: Sendable {
        public let address: HostAddress
        public let connection: Connection
    }

    /// - Parameters:
    ///   - discard: closes a connection that completed after another had won.
    public static func run<Connection: Sendable>(
        _ addresses: [HostAddress], timeout: Duration,
        connect: @escaping @Sendable (HostAddress) async throws -> Connection,
        discard: @escaping @Sendable (Connection) async -> Void
    ) async throws -> Winner<Connection> {
        try await withThrowingTaskGroup(of: Result<Winner<Connection>, any Error>.self) { group in
            for address in addresses {
                group.addTask {
                    do {
                        let connection = try await withTimeout(timeout) { try await connect(address) } late: {
                            await discard($0)
                        }
                        return .success(Winner(address: address, connection: connection))
                    } catch {
                        return .failure(error)
                    }
                }
            }
            var winner: Winner<Connection>?
            var worst: any Error = SSHFailure.unreachable("no address")
            var weight = 0
            for try await result in group {
                switch result {
                case .success(let candidate):
                    if winner == nil {
                        winner = candidate
                        group.cancelAll()
                    } else {
                        await discard(candidate.connection)
                    }
                case .failure(let error):
                    let candidate = (error as? SSHFailure)?.weight ?? 0
                    if candidate > weight { (worst, weight) = (error, candidate) }
                    if winner == nil, (error as? SSHFailure)?.settlesTheRace == true { group.cancelAll() }
                }
            }
            if let winner {
                // The caller gave up while the winner finished.
                if Task.isCancelled {
                    await discard(winner.connection)
                    throw CancellationError()
                }
                return winner
            }
            try Task.checkCancellation()
            throw worst
        }
    }
}

/// Runs `operation` for at most `limit`, then cancels it.
/// - Parameter late: receives a value that arrived after the limit, so that a
///   connection which completes at that moment is closed and not leaked.
func withTimeout<Value: Sendable>(
    _ limit: Duration, operation: @escaping @Sendable () async throws -> Value,
    late: @escaping @Sendable (Value) async -> Void = { _ in }
) async throws -> Value {
    try await withThrowingTaskGroup(of: Value?.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            // Cancellation ends up here too, and must take the same path as the
            // limit: throwing at once would lose a connection that is completing.
            try? await Task.sleep(for: limit)
            return nil
        }
        defer { group.cancelAll() }
        if let first = try await group.next(), let value = first { return value }
        group.cancelAll()
        while let rest = await group.nextResult() {
            if case .success(let value?) = rest { await late(value) }
        }
        try Task.checkCancellation()
        throw SSHFailure.timedOut
    }
}
