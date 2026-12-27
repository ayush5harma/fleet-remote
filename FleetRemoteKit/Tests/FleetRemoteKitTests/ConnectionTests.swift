import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import FleetRemoteKit

struct AddressRaceTests {
    /// Each on a network of its own, so that they race.
    static let addresses = ["192.0.2.1", "192.0.2.2", "192.0.2.3"].map { HostAddress(host: $0, network: .other($0)) }
    /// Two ways to the same place on each of two networks.
    static let pairs = [
        HostAddress(host: "a1", network: .tailscale), HostAddress(host: "b1", network: .netbird),
        HostAddress(host: "a2", network: .tailscale), HostAddress(host: "b2", network: .netbird),
    ]

    /// Every connection is a login attempt to sshd, which locks out an address
    /// that makes too many.
    @Test func aRefusedKeyIsOfferedOncePerNetwork() async {
        let tried = Mutex<[String]>([])
        await #expect(throws: SSHFailure.keyNotAccepted) {
            try await AddressRace.run(Self.pairs, timeout: .seconds(5)) { address -> Int in
                tried.withLock { $0.append(address.host) }
                throw SSHFailure.keyNotAccepted
            } discard: { _ in }
        }
        #expect(tried.withLock { $0.sorted() } == ["a1", "b1"])
    }

    @Test func theNextAddressOfANetworkIsTriedWhenTheFirstLeadsNowhere() async throws {
        let tried = Mutex<[String]>([])
        let winner = try await AddressRace.run(Self.pairs, timeout: .seconds(5)) { address in
            tried.withLock { $0.append(address.host) }
            if address.host != "a2" { throw SSHFailure.refused }
            return address.host
        } discard: { _ in }
        #expect(winner.address.host == "a2")
        #expect(tried.withLock { $0.first { $0.hasPrefix("a") } } == "a1")
    }

    @Test func aSecondAddressIsLeftAloneWhileTheFirstWorks() async throws {
        let tried = Mutex<[String]>([])
        _ = try await AddressRace.run(Array(Self.pairs.filter { $0.network == .tailscale }), timeout: .seconds(5)) { address in
            tried.withLock { $0.append(address.host) }
            try await Task.sleep(for: .milliseconds(50))
        } discard: { _ in }
        #expect(tried.withLock { $0 } == ["a1"])
    }

    @Test func firstSuccessWinsAndTheSlowLoserIsCancelled() async throws {
        let cancelled = Mutex<Set<String>>([])
        let start = ContinuousClock.now
        let winner = try await AddressRace.run(Self.addresses, timeout: .seconds(30)) { address in
            switch address.host {
            case "192.0.2.1": throw SSHFailure.refused
            case "192.0.2.2": return address.host
            default:
                do { try await Task.sleep(for: .seconds(30)) } catch {
                    cancelled.withLock { _ = $0.insert(address.host) }
                    throw error
                }
                return address.host
            }
        } discard: { _ in }
        #expect(winner.address.host == "192.0.2.2")
        #expect(cancelled.withLock { $0 } == ["192.0.2.3"])
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func aSecondWinnerIsClosed() async throws {
        let closed = Mutex<[String]>([])
        let winner = try await AddressRace.run(Array(Self.addresses.prefix(2)), timeout: .seconds(30)) { address in
            // The loser ignores cancellation and completes anyway.
            if address.host == "192.0.2.2" {
                await withCheckedContinuation { done in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { done.resume() }
                }
            }
            return address.host
        } discard: { host in closed.withLock { $0.append(host) } }
        #expect(winner.connection == "192.0.2.1")
        #expect(closed.withLock { $0 } == ["192.0.2.2"])
    }

    @Test func whenAllFailTheMostTellingReasonIsKept() async {
        await #expect(throws: SSHFailure.keyNotAccepted) {
            try await AddressRace.run(Self.addresses, timeout: .seconds(30)) { address -> Int in
                switch address.host {
                case "192.0.2.1": throw SSHFailure.unreachable("no route")
                case "192.0.2.2": throw SSHFailure.keyNotAccepted
                default: throw SSHFailure.timedOut
                }
            } discard: { _ in }
        }
    }

    /// fleet can admit logins from one network and refuse them from another.
    @Test func aRefusedKeyLeavesTimeForAnotherNetwork() async throws {
        let winner = try await AddressRace.run(Self.addresses, timeout: .seconds(30)) { address in
            if address.host == "192.0.2.1" { throw SSHFailure.keyNotAccepted }
            try await Task.sleep(for: address.host == "192.0.2.2" ? .milliseconds(200) : .seconds(30))
        } discard: { _ in }
        #expect(winner.address.host == "192.0.2.2")
    }

    @Test func aRefusedKeyIsReportedAtOnceWhenNothingElseIsTried() async {
        let start = ContinuousClock.now
        await #expect(throws: SSHFailure.keyNotAccepted) {
            try await AddressRace.run([Self.addresses[0]], timeout: .seconds(30), grace: .seconds(20)) { _ in
                throw SSHFailure.keyNotAccepted
            } discard: { (_: Int) in }
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func aRefusedKeyDoesNotCostTheWholeTimeout() async {
        let start = ContinuousClock.now
        await #expect(throws: SSHFailure.keyNotAccepted) {
            try await AddressRace.run(Self.addresses, timeout: .seconds(30)) { address in
                if address.host == "192.0.2.2" { throw SSHFailure.keyNotAccepted }
                try await Task.sleep(for: .seconds(30))
            } discard: { _ in }
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func givesUpAtTheTimeout() async {
        await #expect(throws: SSHFailure.timedOut) {
            try await AddressRace.run(Self.addresses, timeout: .milliseconds(50)) { _ in
                try await Task.sleep(for: .seconds(30))
            } discard: { _ in }
        }
    }

    @Test func noAddressIsAFailure() async {
        await #expect(throws: SSHFailure.self) {
            try await AddressRace.run([], timeout: .seconds(1)) { _ in 1 } discard: { _ in }
        }
    }
}

struct RefreshPaceTests {
    @Test func aHostThatAnswersIsAskedEveryFewSeconds() {
        var pace = RefreshPace()
        for _ in 0..<3 { #expect(pace.next(after: nil) == .seconds(4)) }
    }

    @Test func aHostThatCannotBeReachedIsAskedLessAndLess() {
        var pace = RefreshPace()
        let pauses = (0..<7).map { _ in pace.next(after: SSHFailure.timedOut) }
        #expect(pauses == [5, 10, 20, 40, 60, 60, 60].map { .seconds($0) })
        #expect(pace.next(after: nil) == .seconds(4))
        #expect(pace.next(after: SSHFailure.closed) == .seconds(5))
    }

    /// sshd counts refused logins and locks the address out, for minutes and
    /// even after the key was added.
    @Test func aRefusalStopsUntilTheUserAsks() {
        let key = PresentedHostKey(algorithm: "ssh-ed25519", fingerprint: HostKeyFingerprint(keyA)!)
        for failure in [SSHFailure.keyNotAccepted, .hostKeyUnknown(key), .hostKeyChanged(presented: key, pinned: [])] {
            var pace = RefreshPace()
            #expect(pace.next(after: failure) == nil)
            #expect(pace.isStopped)
            #expect(pace.next(after: SSHFailure.timedOut) == nil)
            #expect(pace.next(after: nil) == .seconds(4))
            #expect(!pace.isStopped)
        }
    }
}

struct HostClientTests {
    private static let sessions = CommandResult(status: 0, output: Data(#"{"sessions":[]}"#.utf8))

    /// The terminal shares the connection with the list.
    @Test func aSlowListingLeavesTheConnectionOpen() async throws {
        let slow = Mutex(true)
        let connection = FakeConnection { command in
            if command.contains("phone-access"), slow.withLock({ $0 }) { try await Task.sleep(for: .seconds(30)) }
            return Self.sessions
        }
        let client = HostClient(host: .example, connector: FakeConnector(connection), commandTimeout: .milliseconds(100))
        await #expect(throws: HostClient.Failure.listingTooSlow) { try await client.sessions() }
        #expect(!connection.isClosed)
        slow.withLock { $0 = false }
        #expect(try await client.sessions().panes.isEmpty)
        #expect(!connection.isClosed)
    }

    @Test func aConnectionThatAnswersNothingIsReplaced() async throws {
        let dead = FakeConnection { _ in
            try await Task.sleep(for: .seconds(30))
            return Self.sessions
        }
        let live = FakeConnection { _ in Self.sessions }
        let client = HostClient(
            host: .example, connector: FakeConnector(dead, live), commandTimeout: .milliseconds(100),
            probeTimeout: .milliseconds(100))
        // Not reused, so there is no retry: the caller hears about it.
        await #expect(throws: SSHFailure.timedOut) { try await client.sessions() }
        #expect(dead.isClosed)
        #expect(try await client.sessions().panes.isEmpty)
    }
}

struct HostKeyTests {
    /// The test vector is a throwaway key; the fingerprint is ssh-keygen's.
    static let line = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAABAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhscHR4f example"

    @Test func pinsMatchOrRefuse() throws {
        let key = try #require(PresentedHostKey(openSSH: Self.line))
        let other = try #require(HostKeyFingerprint(keyB))
        #expect(key.algorithm == "ssh-ed25519")
        #expect(HostKeyPin.check(key, against: [other, key.fingerprint]) == .trusted)
        #expect(HostKeyPin.check(key, against: []) == .unknown(key))
        #expect(HostKeyPin.check(key, against: [other]) == .changed(presented: key, pinned: [other]))
    }

    @Test func fingerprintsHaveOneSpelling() {
        #expect(HostKeyFingerprint(keyA + "=")?.description == keyA)
        for bad in ["", "SHA256:", "sha256:" + keyA.dropFirst(7), keyA + "A", "SHA256:" + String(repeating: "!", count: 43)] {
            #expect(HostKeyFingerprint(bad) == nil)
        }
    }
}

struct DeviceKeyTests {
    @Test func theSameKeyComesBack() throws {
        let store = DeviceKeyStore(storage: MemoryStorage())
        let first = try store.loadOrCreate()
        #expect(try store.loadOrCreate().authorizedKeysLine == first.authorizedKeysLine)
        #expect(try store.replace().authorizedKeysLine != first.authorizedKeysLine)
    }

    @Test func aDamagedKeyIsReportedAndKept() throws {
        let storage = MemoryStorage()
        try storage.write(Data([9, 9, 9]))
        #expect(throws: DeviceKeyStore.Failure.unusable) { try DeviceKeyStore(storage: storage).loadOrCreate() }
        #expect(try storage.read() == Data([9, 9, 9]))
    }

    @Test func softwareKeysAreEd25519() throws {
        let key = try DeviceKey.generate(preferSecureEnclave: false)
        #expect(key.kind == .ed25519)
        #expect(key.authorizedKeysLine.hasPrefix("ssh-ed25519 "))
    }
}
