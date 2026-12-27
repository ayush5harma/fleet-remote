import Foundation

/// What `phone-access pair` hands over. The encoding is in docs/pairing.md.
/// It carries no secret, but it does decide which server the app will trust,
/// so everything in it is validated and the user confirms it before it is kept.
public struct PairingLink: Hashable, Sendable {
    public static let scheme = "fleet-remote"
    static let maximumLength = 4096
    static let maximumAddresses = 16
    static let maximumKeys = 8

    public var name: String
    public var user: String
    public var port: Int
    public var addresses: [HostAddress]
    public var hostKeys: [HostKeyFingerprint]

    public enum Failure: Error, Hashable, LocalizedError {
        case notAPairingLink
        case tooLong
        case newerVersion(String)
        case missing(String)
        case invalid(String)
        case repeated(String)

        public var errorDescription: String? {
            switch self {
            case .notAPairingLink: "This is not a Fleet Remote pairing code."
            case .tooLong: "This pairing code is too long to be a real one."
            case .newerVersion(let version):
                "This pairing code uses format \(version), which this version of the app does not know. Update the app."
            case .missing(let field): "The pairing code has no \(field)."
            case .invalid(let field): "The pairing code has an invalid \(field)."
            case .repeated(let field): "The pairing code gives the \(field) more than once."
            }
        }
    }

    public init(name: String, user: String, port: Int, addresses: [HostAddress], hostKeys: [HostKeyFingerprint]) {
        self.name = name
        self.user = user
        self.port = port
        self.addresses = addresses
        self.hostKeys = hostKeys
    }

    public init(parsing text: String) throws(Failure) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= Self.maximumLength else { throw .tooLong }
        guard let components = URLComponents(string: text), components.scheme?.lowercased() == Self.scheme,
            components.host?.lowercased() == "pair"
        else { throw .notAPairingLink }

        // Unknown names are skipped so that a newer Mac can add fields without
        // breaking the app that is already on the phone.
        var fields: [String: [String]] = [:]
        for item in components.queryItems ?? [] {
            fields[item.name, default: []].append(item.value ?? "")
        }
        func single(_ key: String, called label: String) throws(Failure) -> String? {
            let values = fields[key] ?? []
            // Two values for one field mean two readers could disagree about
            // what the link says; refuse instead of picking one.
            if values.count > 1 { throw .repeated(label) }
            return values.first
        }

        if let version = try single("v", called: "format version"), version != "1" {
            throw .newerVersion(String(version.prefix(8)))
        }

        guard let user = try single("user", called: "user name"), !user.isEmpty else { throw .missing("user name") }
        guard RemoteHost.isValidUser(user) else { throw .invalid("user name") }

        var port = 22
        if let text = try single("port", called: "port") {
            guard let value = Int(text), (1...65535).contains(value) else { throw .invalid("port") }
            port = value
        }

        var addresses: [HostAddress] = []
        // `addr` first: an address works even where the network's DNS does not.
        for value in (fields["addr"] ?? []) + (fields["dns"] ?? []) {
            let parts = value.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
            let network = parts.count == 2 ? String(parts[0]) : "other"
            let host = String(parts[parts.count - 1])
            guard HostAddress.isValidHost(host), Self.isValidNetwork(network) else { throw .invalid("address") }
            let address = HostAddress(host: host, network: NetworkKind(network))
            if !addresses.contains(address) { addresses.append(address) }
        }
        guard !addresses.isEmpty else { throw .missing("address") }
        guard addresses.count <= Self.maximumAddresses else { throw .invalid("number of addresses") }

        var keys: [HostKeyFingerprint] = []
        // Some encoders turn `+` into a space; a fingerprint never has one.
        for value in (fields["key"] ?? []).map({ $0.replacingOccurrences(of: " ", with: "+") }) {
            guard let key = HostKeyFingerprint(value) else { throw .invalid("host key fingerprint") }
            if !keys.contains(key) { keys.append(key) }
        }
        guard !keys.isEmpty else { throw .missing("host key fingerprint") }
        guard keys.count <= Self.maximumKeys else { throw .invalid("number of host keys") }

        let name = Self.cleanName(try single("name", called: "name") ?? "")
        self.init(
            name: name.isEmpty ? addresses[0].host : name, user: user, port: port, addresses: addresses, hostKeys: keys)
    }

    /// The link for these values; tests and the Mac side both follow it.
    public var url: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "pair"
        components.queryItems =
            [
                URLQueryItem(name: "v", value: "1"), URLQueryItem(name: "name", value: name),
                URLQueryItem(name: "user", value: user), URLQueryItem(name: "port", value: String(port)),
            ]
            + addresses.map { URLQueryItem(name: "addr", value: "\($0.network.identifier),\($0.host)") }
            + hostKeys.map { URLQueryItem(name: "key", value: $0.description) }
        return components.url
    }

    public func makeHost() -> RemoteHost {
        RemoteHost(name: name, user: user, port: port, addresses: addresses, pinnedKeys: hostKeys)
    }

    private static func isValidNetwork(_ name: String) -> Bool {
        name.utf8.count <= 32
            && name.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || "0123456789-_".unicodeScalars.contains($0)) }
    }

    /// The name is only shown, but bidirectional overrides and line breaks could
    /// make the confirmation sheet read as something it is not.
    private static func cleanName(_ name: String) -> String {
        let kept = name.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: false
            default: true
            }
        }
        return String(String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces).prefix(64))
    }
}
