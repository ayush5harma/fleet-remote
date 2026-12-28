import Foundation

/// The private network an address belongs to. Only a label for the user: the
/// app treats every address the same way.
public enum NetworkKind: Hashable, Sendable, Codable {
    case tailscale
    case netbird
    case other(String)

    public init(_ name: String) {
        switch name.lowercased() {
        case "tailscale": self = .tailscale
        case "netbird": self = .netbird
        default: self = .other(name)
        }
    }

    /// The word used in the pairing link and the JSON contract.
    public var identifier: String {
        switch self {
        case .tailscale: "tailscale"
        case .netbird: "netbird"
        case .other(let name): name
        }
    }

    public var label: String {
        switch self {
        case .tailscale: "Tailscale"
        case .netbird: "NetBird"
        case .other(let name): name.isEmpty || name == "other" ? "Direct" : name
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(identifier)
    }
}

/// One way to reach a host: an IP address or a DNS name, and its network.
public struct HostAddress: Hashable, Sendable, Codable {
    public var host: String
    public var network: NetworkKind

    public init(host: String, network: NetworkKind) {
        self.host = host
        self.network = network
    }

    /// Accepts IPv4, IPv6 (with a zone) and DNS names, and nothing that could
    /// be mistaken for something else when it is shown to the user.
    public static func isValidHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 253, !host.hasPrefix("-") else { return false }
        return host.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "-"),
                UInt8(ascii: ":"), UInt8(ascii: "%"), UInt8(ascii: "_"):
                true
            default: false
            }
        }
    }
}

/// A Mac or Linux machine the user added.
public struct RemoteHost: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var name: String
    public var user: String
    public var port: Int
    public var addresses: [HostAddress]
    /// Empty only between adding a host by hand and the user confirming the
    /// fingerprint of the first connection.
    public var pinnedKeys: [HostKeyFingerprint]
    /// `tmux -L <name>`, for people who keep sessions on a socket of their own.
    public var tmuxSocket: String?
    /// What the host calls itself, from the pairing code. `name` can differ:
    /// two hosts of one name get a number here. Missing in lists saved before
    /// the app could approve `sudo`.
    public var pairedName: String?

    public init(
        id: UUID = UUID(), name: String, user: String, port: Int = 22,
        addresses: [HostAddress], pinnedKeys: [HostKeyFingerprint] = [], tmuxSocket: String? = nil,
        pairedName: String? = nil
    ) {
        self.id = id
        self.name = name
        self.user = user
        self.port = port
        self.addresses = addresses
        self.pinnedKeys = pinnedKeys
        self.tmuxSocket = tmuxSocket
        self.pairedName = pairedName
    }

    public static func isValidUser(_ user: String) -> Bool {
        !user.isEmpty && user.utf8.count <= 64 && !user.hasPrefix("-")
            && user.unicodeScalars.allSatisfy {
                $0.isASCII && $0.value > 0x20 && $0.value != 0x7F && !"/:;'\"`$&|<>()".unicodeScalars.contains($0)
            }
    }
}
