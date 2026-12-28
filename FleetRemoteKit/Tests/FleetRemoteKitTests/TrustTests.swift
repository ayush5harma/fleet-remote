import Foundation
import Testing

@testable import FleetRemoteKit

/// Every way a link or a first connection could make the app trust the wrong
/// machine.
struct TrustTests {
    private let folder: Folder
    private var book: HostBook

    init() throws {
        folder = try Folder()
        book = HostBook(file: folder.file)
        try book.add(
            RemoteHost(
                name: "example-mac", user: "dev", addresses: [HostAddress(host: "100.64.0.10", network: .tailscale)],
                pinnedKeys: [HostKeyFingerprint(keyA)!]))
    }

    private static func link(
        host: String = "new-mac", user: String = "dev", _ addresses: String = "tailscale.address=100.64.0.9",
        key: String = keyB
    ) throws -> PairingLink {
        try PairingLink(parsing: "fleet-remote://pair?host=\(host)&user=\(user)&\(addresses)&hostkey=\(key)")
    }

    // MARK: Networks

    @Test(arguments: [
        ("100.64.0.0", "tailscale", true), ("100.127.255.255", "tailscale", true), ("100.63.255.255", "tailscale", false),
        ("100.128.0.0", "tailscale", false), ("203.0.113.5", "tailscale", false), ("192.168.1.2", "tailscale", false),
        ("fd7a:115c:a1e0::1", "tailscale", true), ("fd7a:115c:a1e1::1", "tailscale", false),
        ("::ffff:100.64.0.1", "tailscale", false), ("example-mac.example.ts.net", "tailscale", true),
        ("EXAMPLE-MAC.EXAMPLE.TS.NET.", "tailscale", true), ("example-mac", "tailscale", false),
        ("ts.net.example.com", "tailscale", false), ("evilts.net", "tailscale", false), (".ts.net", "tailscale", false),
        ("100.64.0.1", "netbird", true), ("203.0.113.5", "netbird", false), ("fd7a:115c:a1e0::1", "netbird", false),
        ("example-mac.netbird.cloud", "netbird", true), ("example-mac.netbird.selfhosted", "netbird", true),
        ("example-mac.example.ts.net", "netbird", false),
        ("10.1.2.3", "lan", true), ("172.16.0.1", "lan", true), ("172.32.0.1", "lan", false), ("192.168.1.2", "lan", true),
        ("169.254.1.1", "lan", true), ("127.0.0.1", "lan", true), ("fe80::1", "lan", true), ("fd00::1", "lan", true),
        ("2001:db8::1", "lan", false), ("::1", "lan", true), ("203.0.113.5", "lan", false),
        ("example-mac.local", "lan", true), ("example-mac.home.arpa", "lan", true), ("example.com", "lan", false),
        // Another way to write 203.0.113.5.
        ("3405803781", "lan", false),
    ])
    func knowsWhichAddressesANetworkHandsOut(host: String, network: String, inside: Bool) {
        #expect(HostAddress(host: host, network: NetworkKind(network)).isInItsNetwork == inside)
    }

    // MARK: Links

    @Test mutating func anOrdinaryLinkNeedsOneYes() throws {
        let link = try Self.link()
        let review = book.review(link)
        #expect(review.outcome == .new)
        #expect(!review.needsSecondConfirmation)
        let id = try book.accept(link, doubleChecked: false)
        #expect(book.hosts.last?.id == id)
        #expect(book.hosts.last?.pinnedKeys.map(\.description) == [keyB])
        #expect(HostBook(file: folder.file).hosts.count == 2)
    }

    @Test(arguments: ["example-mac", "Example-Mac", "example%20mac", "example%E2%80%91mac", "%EF%BD%85xample-mac"])
    mutating func aLinkPosingAsASavedMacIsNamedAsSuch(name: String) throws {
        let link = try Self.link(host: name)
        let review = book.review(link)
        #expect(review.outcome == .new)
        #expect(review.namesakes.map(\.name) == ["example-mac"])
        #expect(review.needsSecondConfirmation)
        #expect(throws: HostBook.Refusal.needsSecondConfirmation) { try book.accept(link, doubleChecked: false) }
        #expect(book.hosts.count == 1)

        // Agreed twice, it is saved under a name that cannot be mistaken.
        try book.accept(link, doubleChecked: true)
        #expect(book.hosts[0].pinnedKeys.map(\.description) == [keyA])
        #expect(book.hosts[1].name == "\(link.name) (2)")
    }

    @Test mutating func aPublicAddressNeedsASecondYesAndLosesItsLabel() throws {
        let link = try Self.link("tailscale.address=203.0.113.5&netbird.address=100.64.0.7")
        let review = book.review(link)
        #expect(review.strangers.map(\.host) == ["203.0.113.5"])
        #expect(throws: HostBook.Refusal.needsSecondConfirmation) { try book.accept(link, doubleChecked: false) }
        try book.accept(link, doubleChecked: true)
        #expect(book.hosts[1].addresses.map(\.network.label) == ["Direct", "NetBird"])
    }

    @Test mutating func anUpdateKeepsTheNameAndTheKeys() throws {
        let link = try PairingLink(
            parsing: "fleet-remote://pair?host=renamed&user=dev&port=2222&tailscale.address=100.64.0.44&hostkey=\(keyA)&hostkey=\(keyB)")
        let before = book.hosts[0]
        let review = book.review(link)
        #expect(review.outcome == .update(before))
        #expect(review.untrustedKeys.map(\.description) == [keyB])
        #expect(try book.accept(link, doubleChecked: false) == before.id)
        #expect(book.hosts.count == 1)
        #expect(book.hosts[0].name == "example-mac")
        #expect(book.hosts[0].port == 2222)
        #expect(book.hosts[0].addresses.map(\.host) == ["100.64.0.44"])
        #expect(book.hosts[0].pinnedKeys.map(\.description) == [keyA])
    }

    @Test mutating func anUpdateToAPublicAddressNeedsASecondYes() throws {
        let link = try Self.link("tailscale.address=203.0.113.5", key: keyA)
        #expect(throws: HostBook.Refusal.needsSecondConfirmation) { try book.accept(link, doubleChecked: false) }
        #expect(book.hosts[0].addresses.map(\.host) == ["100.64.0.10"])
    }

    /// Whatever account it asks for.
    @Test(arguments: ["dev", "root"])
    mutating func aLinkCannotReplaceAKey(user: String) throws {
        let link = try Self.link(user: user, "tailscale.address=100.64.0.10")
        #expect(book.review(link).outcome == .conflict(book.hosts[0]))
        #expect(throws: HostBook.Refusal.conflict("example-mac")) { try book.accept(link, doubleChecked: true) }
        #expect(book.hosts.count == 1)
    }

    /// Host keys are public, so a stranger's code can list one beside its own.
    @Test mutating func aKeyInCommonDoesNotMakeAStrangerTheSameMac() throws {
        var link = try Self.link(host: "example-mac", user: "root", "tailscale.address=100.64.0.66", key: keyA)
        link = PairingLink(name: link.name, user: link.user, port: link.port, addresses: link.addresses, hostKeys: link.hostKeys + [HostKeyFingerprint(keyB)!])
        let review = book.review(link)
        #expect(review.sameMachine == nil)
        #expect(review.namesakes == [book.hosts[0]])
        #expect(throws: HostBook.Refusal.needsSecondConfirmation) { try book.accept(link, doubleChecked: false) }
        let stranger = try book.accept(link, doubleChecked: true)
        #expect(book.nameInApprovals(of: stranger) == nil && book.nameInApprovals(of: book.hosts[0].id) == nil)
    }

    @Test mutating func anotherAccountOnTheSameMacIsItsOwnEntry() throws {
        let link = try Self.link(host: "example-mac", user: "root", "tailscale.address=100.64.0.10", key: keyA)
        let review = book.review(link)
        #expect(review.outcome == .new)
        #expect(review.sameMachine == book.hosts[0])
        // It has the same key, so it is not an impostor.
        #expect(review.namesakes.isEmpty)
        try book.accept(link, doubleChecked: false)
        #expect(book.hosts.map(\.user) == ["dev", "root"])
        #expect(book.hosts.map(\.name) == ["example-mac", "example-mac (2)"])
    }

    // MARK: First connection

    private static func presented(_ key: String) -> PresentedHostKey {
        PresentedHostKey(algorithm: "ssh-ed25519", fingerprint: HostKeyFingerprint(key)!)
    }
    private mutating func typedIn(_ address: String, port: Int = 22) throws -> RemoteHost.ID {
        let host = RemoteHost(
            name: "typed", user: "dev", port: port, addresses: [HostAddress(host: address, network: .other("other"))])
        try book.add(host)
        return host.id
    }

    @Test mutating func aNewMachineIsPinnedOnce() throws {
        let id = try typedIn("192.0.2.30")
        #expect(book.firstContact(Self.presented(keyB), for: id) == .new)
        try book.trust(Self.presented(keyB), for: id, doubleChecked: false)
        #expect(HostBook(file: folder.file).hosts[1].pinnedKeys.map(\.description) == [keyB])
        #expect(throws: HostBook.Refusal.alreadyPinned) {
            try book.trust(Self.presented(keyA), for: id, doubleChecked: true)
        }
        #expect(book.hosts[1].pinnedKeys.map(\.description) == [keyB])
    }

    @Test mutating func aKnownKeyIsRecognisedAnywhere() throws {
        let id = try typedIn("192.0.2.30")
        #expect(book.firstContact(Self.presented(keyA), for: id) == .known(book.hosts[0]))
        try book.trust(Self.presented(keyA), for: id, doubleChecked: false)
    }

    @Test mutating func anotherKeyAtAPinnedAddressNeedsASecondYes() throws {
        let id = try typedIn("100.64.0.10")
        #expect(book.firstContact(Self.presented(keyB), for: id) == .contradicts(book.hosts[0]))
        #expect(throws: HostBook.Refusal.needsSecondConfirmation) {
            try book.trust(Self.presented(keyB), for: id, doubleChecked: false)
        }
        #expect(book.hosts[1].pinnedKeys.isEmpty)
        try book.trust(Self.presented(keyB), for: id, doubleChecked: true)
        #expect(book.hosts[0].pinnedKeys.map(\.description) == [keyA])
    }

    @Test mutating func anotherPortIsAnotherServer() throws {
        let id = try typedIn("100.64.0.10", port: 2222)
        #expect(book.firstContact(Self.presented(keyB), for: id) == .new)
    }
}
