import Foundation
import Network

extension HostAddress {
    /// Whether this is an address its network hands out. A label in a pairing
    /// link is only a claim, and "Tailscale" beside an address on the open
    /// internet would vouch for a machine that Tailscale never saw. For a
    /// network the app does not know, any private address will do.
    public var isInItsNetwork: Bool {
        // The same parser as the connection's, so that an unusual spelling of an
        // address cannot be judged as one thing and dialled as another.
        if let address = IPv4Address(host) {
            let bytes = Array(address.rawValue)
            let shared = bytes[0] == 100 && bytes[1] & 0xC0 == 64  // 100.64.0.0/10
            switch network {
            case .tailscale, .netbird: return shared
            case .other:
                return shared || bytes[0] == 10 || bytes[0] == 127 || bytes[0] == 172 && bytes[1] & 0xF0 == 16
                    || bytes[0] == 192 && bytes[1] == 168 || bytes[0] == 169 && bytes[1] == 254
            }
        }
        if let address = IPv6Address(host) {
            let bytes = Array(address.rawValue)
            switch network {
            case .tailscale: return bytes.starts(with: [0xFD, 0x7A, 0x11, 0x5C, 0xA1, 0xE0])
            case .netbird: return false
            case .other:
                return bytes[0] & 0xFE == 0xFC || bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80 || address.isLoopback
            }
        }
        var name = host.lowercased()
        if name.hasSuffix(".") { name.removeLast() }
        let suffixes =
            switch network {
            case .tailscale: [".ts.net"]
            case .netbird: [".netbird.cloud", ".netbird.selfhosted"]
            // Reserved for private use, so nobody can register them.
            case .other: [".local", ".home.arpa", ".internal"]
            }
        return suffixes.contains { name.hasSuffix($0) && name.count > $0.count }
    }
}
