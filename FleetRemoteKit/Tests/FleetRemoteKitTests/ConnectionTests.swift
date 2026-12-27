import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import FleetRemoteKit

struct AddressRaceTests {
    static let addresses = ["192.0.2.1", "192.0.2.2", "192.0.2.3"].map { HostAddress(host: $0, network: .tailscale) }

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

struct HostStoreTests {
    @Test func hostsSurviveARestart() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/hosts.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = HostStore(file: file)
        #expect(try store.load().isEmpty)
        try store.save([.example])
        #expect(try store.load().first?.pinnedKeys.map(\.description) == [keyA])
        #expect(try store.load().first?.addresses.first?.network == .tailscale)
    }
}
