import CryptoKit
import Foundation

/// An OpenSSH `SHA256:...` host key fingerprint, the form `ssh-keygen -lf`
/// prints, so the user can compare it by eye.
public struct HostKeyFingerprint: Hashable, Sendable, Codable, CustomStringConvertible {
    public let description: String

    /// `nil` unless the text is `SHA256:` and the base64 of exactly 32 bytes.
    public init?(_ text: String) {
        let prefix = "SHA256:"
        guard text.hasPrefix(prefix) else { return nil }
        var base64 = String(text.dropFirst(prefix.count))
        while base64.hasSuffix("=") { base64.removeLast() }
        guard base64.utf8.count == 43, let digest = Data(base64Encoded: base64 + "="), digest.count == 32 else {
            return nil
        }
        // Rebuilt from the bytes: base64 lets several texts decode to the same
        // digest, and two spellings of one pin would compare as different.
        self.init(digest: digest)
    }

    /// - Parameter wireKey: the key in SSH wire format, the decoded middle field
    ///   of an OpenSSH public key line.
    public init(wireKey: Data) {
        self.init(digest: Data(SHA256.hash(data: wireKey)))
    }

    private init(digest: Data) {
        var base64 = digest.base64EncodedString()
        while base64.hasSuffix("=") { base64.removeLast() }
        description = "SHA256:" + base64
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let value = Self(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a SHA256 fingerprint")
        }
        self = value
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// The key a server presented.
public struct PresentedHostKey: Hashable, Sendable {
    public let algorithm: String
    public let fingerprint: HostKeyFingerprint

    public init(algorithm: String, fingerprint: HostKeyFingerprint) {
        self.algorithm = algorithm
        self.fingerprint = fingerprint
    }

    /// - Parameter openSSH: `algorithm base64 [comment]`.
    public init?(openSSH: String) {
        let fields = openSSH.split(separator: " ")
        guard fields.count >= 2, let wire = Data(base64Encoded: String(fields[1])) else { return nil }
        self.init(algorithm: String(fields[0]), fingerprint: HostKeyFingerprint(wireKey: wire))
    }
}

public enum HostKeyVerdict: Hashable, Sendable {
    case trusted
    /// Nothing is pinned yet: the user has to confirm this key first.
    case unknown(PresentedHostKey)
    case changed(presented: PresentedHostKey, pinned: [HostKeyFingerprint])
}

public enum HostKeyPin {
    /// The only place that decides whether a server is the one it claims to be.
    public static func check(_ presented: PresentedHostKey, against pinned: [HostKeyFingerprint]) -> HostKeyVerdict {
        if pinned.isEmpty { return .unknown(presented) }
        return pinned.contains(presented.fingerprint) ? .trusted : .changed(presented: presented, pinned: pinned)
    }
}
