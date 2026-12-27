import Foundation

/// Tries every network of a host at once and keeps the first that works. The
/// phone cannot know which one is up, and trying them in turn would cost a full
/// timeout for each one that is not. The addresses of one network lead to the
/// same place, so those are tried in turn: each attempt is a login to sshd, and
/// OpenSSH locks out an address that makes too many that come to nothing.
public enum AddressRace {
    public struct Winner<Connection: Sendable>: Sendable {
        public let address: HostAddress
        public let connection: Connection
    }

    /// - Parameters:
    ///   - timeout: for each address.
    ///   - grace: how long the other networks still have once one has refused
    ///     the key. A host can accept logins from some networks only, so one
    ///     refusal does not speak for all; a key that is not enrolled should
    ///     not cost the whole timeout either.
    ///   - discard: closes a connection that completed after another had won.
    public static func run<Connection: Sendable>(
        _ addresses: [HostAddress], timeout: Duration, grace: Duration = .seconds(2),
        connect: @escaping @Sendable (HostAddress) async throws -> Connection,
        discard: @escaping @Sendable (Connection) async -> Void
    ) async throws -> Winner<Connection> {
        let networks = Dictionary(grouping: addresses, by: \.network)
        return try await withThrowingTaskGroup(of: Result<Winner<Connection>, any Error>?.self) { group in
            for addresses in networks.values {
                group.addTask { await tryInTurn(addresses, timeout: timeout, connect: connect, discard: discard) }
            }
            var winner: Winner<Connection>?
            var worst: any Error = SSHFailure.unreachable("no address")
            var pending = networks.count
            for try await result in group {
                guard let result else {
                    group.cancelAll()
                    continue
                }
                pending -= 1
                switch result {
                case .success(let candidate):
                    if winner == nil {
                        winner = candidate
                        group.cancelAll()
                    } else {
                        await discard(candidate.connection)
                    }
                case .failure(let error):
                    worst = moreTelling(worst, error)
                    guard winner == nil else { break }
                    switch error as? SSHFailure {
                    case .hostKeyUnknown:
                        // The user has to confirm a key before anything else.
                        group.cancelAll()
                    case .keyNotAccepted:
                        group.addTask {
                            try? await Task.sleep(for: grace)
                            return nil
                        }
                    default: break
                    }
                }
                // Ends the wait for a grace period nobody needs any more.
                if pending == 0 { group.cancelAll() }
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

    private static func tryInTurn<Connection: Sendable>(
        _ addresses: [HostAddress], timeout: Duration,
        connect: @escaping @Sendable (HostAddress) async throws -> Connection,
        discard: @escaping @Sendable (Connection) async -> Void
    ) async -> Result<Winner<Connection>, any Error> {
        var worst: any Error = SSHFailure.unreachable("no address")
        for address in addresses {
            do {
                let connection = try await withTimeout(timeout) { try await connect(address) } late: { await discard($0) }
                return .success(Winner(address: address, connection: connection))
            } catch {
                switch error as? SSHFailure {
                // The host itself answered; its other names would say the same.
                case .keyNotAccepted, .hostKeyUnknown: return .failure(error)
                default: worst = moreTelling(worst, error)
                }
                if Task.isCancelled { break }
            }
        }
        return .failure(worst)
    }

    private static func moreTelling(_ a: any Error, _ b: any Error) -> any Error {
        func weight(_ error: any Error) -> Int { (error as? SSHFailure)?.weight ?? 0 }
        return weight(b) > weight(a) ? b : a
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
