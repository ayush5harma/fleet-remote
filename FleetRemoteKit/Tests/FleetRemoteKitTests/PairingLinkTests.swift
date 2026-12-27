import Foundation
import Testing

@testable import FleetRemoteKit

let keyA = "SHA256:" + String(repeating: "A", count: 43)
let keyB = "SHA256:" + String(repeating: "B", count: 42) + "A"

struct PairingLinkTests {
    @Test func readsACompleteLink() throws {
        let link = try PairingLink(
            parsing: """
                fleet-remote://pair?v=1&name=example-mac&user=dev&port=2222\
                &addr=tailscale,192.0.2.10&addr=netbird,198.51.100.7&dns=tailscale,example-mac.example\
                &key=\(keyA)&key=\(keyB)&colour=blue

                """)
        #expect(link.name == "example-mac")
        #expect(link.user == "dev")
        #expect(link.port == 2222)
        #expect(
            link.addresses == [
                HostAddress(host: "192.0.2.10", network: .tailscale),
                HostAddress(host: "198.51.100.7", network: .netbird),
                HostAddress(host: "example-mac.example", network: .tailscale),
            ])
        #expect(link.hostKeys.map(\.description) == [keyA, keyB])
    }

    @Test func survivesARoundTrip() throws {
        let digest = Data((0..<32).map { UInt8($0 * 8 + 7) })
        let key = HostKeyFingerprint(wireKey: digest)
        let link = PairingLink(
            name: "Büro & \"Mac\" 🚀", user: "dev", port: 22,
            addresses: [HostAddress(host: "2001:db8::1", network: .other("lan"))], hostKeys: [key])
        #expect(try PairingLink(parsing: #require(link.url).absoluteString) == link)
    }

    @Test func fillsInDefaults() throws {
        let link = try PairingLink(parsing: "FLEET-REMOTE://pair?user=dev&addr=192.0.2.10&key=\(keyA)")
        #expect(link.port == 22)
        #expect(link.name == "192.0.2.10")
        #expect(link.addresses == [HostAddress(host: "192.0.2.10", network: .other("other"))])
    }

    @Test func acceptsAPlusThatBecameASpace() throws {
        let plus = "SHA256:+" + String(repeating: "A", count: 42)
        let link = try PairingLink(
            parsing: "fleet-remote://pair?user=dev&addr=192.0.2.10&key=\(plus.replacingOccurrences(of: "+", with: "%20"))")
        #expect(link.hostKeys.map(\.description) == [plus])
    }

    @Test(arguments: [
        ("", PairingLink.Failure.notAPairingLink),
        ("https://example.com/pair?user=dev", .notAPairingLink),
        ("fleet-remote://open?user=dev", .notAPairingLink),
        ("fleet-remote://pair?v=2&user=dev&addr=192.0.2.10&key=\(keyA)", .newerVersion("2")),
        ("fleet-remote://pair?addr=192.0.2.10&key=\(keyA)", .missing("user name")),
        ("fleet-remote://pair?user=dev&key=\(keyA)", .missing("address")),
        ("fleet-remote://pair?user=dev&addr=192.0.2.10", .missing("host key fingerprint")),
        ("fleet-remote://pair?user=dev&addr=192.0.2.10&key=SHA256:short", .invalid("host key fingerprint")),
        ("fleet-remote://pair?user=dev&addr=192.0.2.10&key=MD5:00:11", .invalid("host key fingerprint")),
        ("fleet-remote://pair?user=dev&port=0&addr=192.0.2.10&key=\(keyA)", .invalid("port")),
        ("fleet-remote://pair?user=dev&port=65536&addr=192.0.2.10&key=\(keyA)", .invalid("port")),
        ("fleet-remote://pair?user=dev&user=root&addr=192.0.2.10&key=\(keyA)", .repeated("user name")),
        ("fleet-remote://pair?user=-oProxyCommand%3Dx&addr=192.0.2.10&key=\(keyA)", .invalid("user name")),
        ("fleet-remote://pair?user=de%0Av&addr=192.0.2.10&key=\(keyA)", .invalid("user name")),
        ("fleet-remote://pair?user=dev&addr=tailscale,a%3Brm%20-rf&key=\(keyA)", .invalid("address")),
        ("fleet-remote://pair?user=dev&addr=tail%20scale,192.0.2.10&key=\(keyA)", .invalid("address")),
        ("fleet-remote://pair?user=dev&addr=tailscale,&key=\(keyA)", .invalid("address")),
        ("fleet-remote://pair?user=dev&addr=192.0.2.10&key=\(keyA)&x=" + String(repeating: "x", count: 5000), .tooLong),
        (
            "fleet-remote://pair?user=dev&key=\(keyA)" + (0..<17).map { "&addr=192.0.2.\($0)" }.joined(),
            .invalid("number of addresses")
        ),
    ])
    func refuses(text: String, failure: PairingLink.Failure) {
        #expect(throws: failure) { try PairingLink(parsing: text) }
    }

    @Test func dropsCharactersThatDisguiseAName() throws {
        let link = try PairingLink(
            parsing: "fleet-remote://pair?name=good%E2%80%AEevil%0Aline&user=dev&addr=192.0.2.10&key=\(keyA)")
        #expect(link.name == "goodevilline")
    }

    @Test func pairingAgainRefreshesAddressesButNeverPins() throws {
        var hosts: [RemoteHost] = []
        let first = try PairingLink(parsing: "fleet-remote://pair?user=dev&addr=192.0.2.10&key=\(keyA)")
        guard case .added(let id) = hosts.apply(first) else { return #expect(Bool(false)) }

        let moved = try PairingLink(
            parsing: "fleet-remote://pair?user=dev&addr=198.51.100.7&key=\(keyA)&key=\(keyB)")
        #expect(hosts.apply(moved) == .updated(id))
        #expect(hosts[0].addresses.map(\.host) == ["198.51.100.7"])
        #expect(hosts[0].pinnedKeys.map(\.description) == [keyA])

        let impostor = try PairingLink(parsing: "fleet-remote://pair?user=dev&addr=198.51.100.7&key=\(keyB)")
        #expect(hosts.apply(impostor) == .conflicts(id))
        #expect(hosts.count == 1)
        #expect(hosts[0].pinnedKeys.map(\.description) == [keyA])
    }
}
