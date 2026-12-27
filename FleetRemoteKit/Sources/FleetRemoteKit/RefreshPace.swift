import Foundation

/// How long to wait before a host is asked for its sessions again. OpenSSH
/// slows down and then locks out an address whose logins keep failing, for up
/// to ten minutes and even once the key was added, so a refusal ends the
/// asking until the user says to go on.
public struct RefreshPace: Sendable {
    private var failures = 0
    public private(set) var isStopped = false

    public init() {}

    /// - Parameter error: `nil` after a list arrived.
    /// - Returns: `nil` when only the user can change the answer.
    public mutating func next(after error: (any Error)?) -> Duration? {
        guard let error else {
            self = Self()
            return .seconds(4)
        }
        if (error as? SSHFailure)?.needsTheUser == true { isStopped = true }
        guard !isStopped else { return nil }
        failures = min(failures + 1, 5)
        return .seconds(min(5 << (failures - 1), 60))
    }
}
