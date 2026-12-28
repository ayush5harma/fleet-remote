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

/// How soon a Mac that stopped sending requests to approve is asked for them
/// again. Nobody taps for it, so it must not take long.
public struct ListeningPace: Sendable {
    private var pace = RefreshPace()
    private var timesTaken = 0

    public init() {}

    /// Whether something else has the one place there is. The first time it can
    /// be this device's own last watch, which the Mac has not noticed the end of.
    public var isTaken: Bool { timesTaken > 1 }

    /// - Parameter hasKey: whether that Mac had this device's key, so that its
    ///   `sudo` may be waiting for this device.
    public mutating func next(after error: any Error, hasKey: Bool) -> Duration {
        switch error {
        case HostClient.WatchFailure.elsewhere:
            timesTaken += 1
            // sshd takes up to a minute to notice that a phone has gone without
            // a word.
            return .seconds(timesTaken == 1 ? 3 : timesTaken <= 12 ? 5 : 20)
        case HostClient.WatchFailure.turnedOff, HostClient.WatchFailure.notOffered:
            return .seconds(60)
        default:
            let pause = pace.next(after: error) ?? .seconds(60)
            // A connection that failed is back when the network is.
            return hasKey && error is SSHFailure ? min(pause, .seconds(10)) : pause
        }
    }
}
