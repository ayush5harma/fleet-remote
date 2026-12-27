import Foundation
import Testing

@testable import FleetRemoteKit

let keyA = "SHA256:" + String(repeating: "A", count: 43)
let keyB = "SHA256:" + String(repeating: "B", count: 42) + "A"

struct PairingLinkTests {
    @Test func readsACompleteLink() throws {
        let link = try PairingLink(
            parsing: """
                fleet-remote://pair?v=1&host=example-mac&user=dev&port=2222\
                &tailscale.address=192.0.2.10&tailscale.dnsName=example-mac.example&netbird.address=198.51.100.7\
                &hostkey=\(keyA)&hostkey=\(keyB)&colour=blue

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

    /// What fleet's `phone-access pair` printed on 2026-12-28 with a scratch
    /// Ed25519 and RSA key, so a change on either side shows up here.
    @Test func readsWhatPhoneAccessPrints() throws {
        let link = try PairingLink(
            parsing: """
                fleet-remote://pair?v=1&host=example-mac&user=dev&port=22&tailscale.address=192.0.2.10&tailscale.dnsName=example-mac.example\
                &hostkey=SHA256%3ATyQQBhLoNjF%2BNjw2RbrAUgFxwQ7si11YTwj2olO%2FuOI\
                &hostkey=SHA256%3A60IlVqtLZS0OxqAQbbw44lliLXuGkmeQ2b8pQ80rP6Q
                """)
        #expect(link.name == "example-mac")
        #expect(
            link.addresses == [
                HostAddress(host: "192.0.2.10", network: .tailscale),
                HostAddress(host: "example-mac.example", network: .tailscale),
            ])
        #expect(
            link.hostKeys.map(\.description) == [
                "SHA256:TyQQBhLoNjF+Njw2RbrAUgFxwQ7si11YTwj2olO/uOI", "SHA256:60IlVqtLZS0OxqAQbbw44lliLXuGkmeQ2b8pQ80rP6Q",
            ])
    }

    /// `phone-access` encodes all but letters, digits and `-_.~`.
    @Test func readsFullyEncodedValues() throws {
        let key = HostKeyFingerprint(wireKey: Data((0..<32).map { UInt8($0 * 8 + 7) }))
        let name = "Büro & \"Mac\" + 🚀"
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")
        let query = [("host", name), ("user", "dev"), ("lan.address", "2001:db8::1"), ("hostkey", key.description)]
            .map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: plain)!)" }.joined(separator: "&")
        #expect(
            try PairingLink(parsing: "fleet-remote://pair?v=1&\(query)")
                == PairingLink(
                    name: name, user: "dev", port: 22,
                    addresses: [HostAddress(host: "2001:db8::1", network: .other("lan"))], hostKeys: [key]))
    }

    @Test func fillsInDefaults() throws {
        let link = try PairingLink(parsing: "FLEET-REMOTE://pair?user=dev&lan.address=192.0.2.10&hostkey=\(keyA)")
        #expect(link.port == 22)
        #expect(link.name == "192.0.2.10")
        #expect(link.addresses == [HostAddress(host: "192.0.2.10", network: .other("lan"))])
    }

    @Test func acceptsAPlusThatBecameASpace() throws {
        let plus = "SHA256:+" + String(repeating: "A", count: 42)
        let link = try PairingLink(
            parsing: "fleet-remote://pair?user=dev&lan.address=192.0.2.10&hostkey=\(plus.replacingOccurrences(of: "+", with: "%20"))")
        #expect(link.hostKeys.map(\.description) == [plus])
    }

    @Test(arguments: [
        ("", PairingLink.Failure.notAPairingLink),
        ("https://example.com/pair?user=dev", .notAPairingLink),
        ("fleet-remote://open?user=dev", .notAPairingLink),
        ("fleet-remote://pair?v=2&user=dev&lan.address=192.0.2.10&hostkey=\(keyA)", .newerVersion("2")),
        ("fleet-remote://pair?lan.address=192.0.2.10&hostkey=\(keyA)", .missing("user name")),
        ("fleet-remote://pair?user=dev&hostkey=\(keyA)", .missing("address")),
        ("fleet-remote://pair?user=dev&lan.address=192.0.2.10", .missing("host key fingerprint")),
        ("fleet-remote://pair?user=dev&lan.address=192.0.2.10&hostkey=SHA256:short", .invalid("host key fingerprint")),
        ("fleet-remote://pair?user=dev&lan.address=192.0.2.10&hostkey=MD5:00:11", .invalid("host key fingerprint")),
        ("fleet-remote://pair?user=dev&port=0&lan.address=192.0.2.10&hostkey=\(keyA)", .invalid("port")),
        ("fleet-remote://pair?user=dev&port=65536&lan.address=192.0.2.10&hostkey=\(keyA)", .invalid("port")),
        ("fleet-remote://pair?user=dev&user=root&lan.address=192.0.2.10&hostkey=\(keyA)", .repeated("user name")),
        ("fleet-remote://pair?user=-oProxyCommand%3Dx&lan.address=192.0.2.10&hostkey=\(keyA)", .invalid("user name")),
        ("fleet-remote://pair?user=de%0Av&lan.address=192.0.2.10&hostkey=\(keyA)", .invalid("user name")),
        ("fleet-remote://pair?user=dev&tailscale.address=a%3Brm%20-rf&hostkey=\(keyA)", .invalid("address")),
        ("fleet-remote://pair?user=dev&tail%20scale.address=192.0.2.10&hostkey=\(keyA)", .missing("address")),
        ("fleet-remote://pair?user=dev&tailscale.address=&hostkey=\(keyA)", .invalid("address")),
        ("fleet-remote://pair?user=dev&lan.address=192.0.2.10&hostkey=\(keyA)&x=" + String(repeating: "x", count: 5000), .tooLong),
        (
            "fleet-remote://pair?user=dev&hostkey=\(keyA)" + (0..<17).map { "&lan.address=192.0.2.\($0)" }.joined(),
            .invalid("number of addresses")
        ),
    ])
    func refuses(text: String, failure: PairingLink.Failure) {
        #expect(throws: failure) { try PairingLink(parsing: text) }
    }

    @Test func dropsCharactersThatDisguiseAName() throws {
        let link = try PairingLink(
            parsing: "fleet-remote://pair?host=good%E2%80%AEevil%0Aline&user=dev&lan.address=192.0.2.10&hostkey=\(keyA)")
        #expect(link.name == "goodevilline")
    }

    @Test func pairingAgainRefreshesAddressesButNeverPins() throws {
        var hosts: [RemoteHost] = []
        let first = try PairingLink(parsing: "fleet-remote://pair?user=dev&lan.address=192.0.2.10&hostkey=\(keyA)")
        guard case .added(let id) = hosts.apply(first) else { return #expect(Bool(false)) }

        let moved = try PairingLink(
            parsing: "fleet-remote://pair?user=dev&lan.address=198.51.100.7&hostkey=\(keyA)&hostkey=\(keyB)")
        #expect(hosts.apply(moved) == .updated(id))
        #expect(hosts[0].addresses.map(\.host) == ["198.51.100.7"])
        #expect(hosts[0].pinnedKeys.map(\.description) == [keyA])

        let impostor = try PairingLink(parsing: "fleet-remote://pair?user=dev&lan.address=198.51.100.7&hostkey=\(keyB)")
        #expect(hosts.apply(impostor) == .conflicts(id))
        #expect(hosts.count == 1)
        #expect(hosts[0].pinnedKeys.map(\.description) == [keyA])
    }
}
