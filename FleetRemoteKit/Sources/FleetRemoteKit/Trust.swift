import Foundation

/// What a pairing link would do, worked out before it does it: a link can come
/// from anywhere, and it decides which machine this app trusts.
public struct PairingReview: Hashable, Sendable {
    public enum Outcome: Hashable, Sendable {
        case new
        /// The same machine and account, recognised by a key: its port and
        /// addresses would change, its name and keys would not.
        case update(RemoteHost)
        /// A saved host at the same address has other keys. A link must never
        /// be able to replace a pin, so the user has to remove that host first.
        case conflict(RemoteHost)
    }

    public let link: PairingLink
    public let outcome: Outcome
    /// For a new entry: the saved host with the same key, under another account.
    public let sameMachine: RemoteHost?
    /// Saved hosts that a new one would be mistaken for.
    public let namesakes: [RemoteHost]
    /// Addresses that are not in the network the link says they are in.
    public let strangers: [HostAddress]
    /// The name the host's `sudo` requests have to carry after an update, where
    /// that is another one than now.
    public let newNameInApprovals: String?
    /// Keys an update would leave out.
    public let untrustedKeys: [HostKeyFingerprint]

    public var needsSecondConfirmation: Bool { !namesakes.isEmpty || !strangers.isEmpty }
}

/// What is already known about a key that a host without a pin presents.
public enum FirstContact: Hashable, Sendable {
    case new
    /// It is the pinned key of a saved host.
    case known(RemoteHost)
    /// A saved host at the same address and port has another key.
    case contradicts(RemoteHost)
}

extension HostBook {
    public func review(_ link: PairingLink) -> PairingReview {
        let outcome: PairingReview.Outcome
        var namesakes: [RemoteHost] = []
        var sameMachine: RemoteHost?
        var untrusted: [HostKeyFingerprint] = []
        var newName: String?
        if let saved = hosts.first(where: { $0.user == link.user && !$0.pinsAreDisjoint(with: link.hostKeys) }) {
            outcome = .update(saved)
            untrusted = link.hostKeys.filter { !saved.pinnedKeys.contains($0) }
            // A link must not give a host the name of another one, whose
            // requests it could then pass on as its own.
            if saved.ownName != link.name, !hosts.contains(where: { $0.id != saved.id && $0.ownName == link.name }) {
                newName = link.name
            }
        } else if let saved = hosts.first(where: {
            !$0.pinnedKeys.isEmpty && $0.pinsAreDisjoint(with: link.hostKeys)
                && $0.answers(at: link.addresses, port: link.port)
        }) {
            outcome = .conflict(saved)
        } else {
            outcome = .new
            // One key in common proves nothing here: they are public, and the
            // others would be trusted too. A stranger holds none of these.
            func isSame(_ host: RemoteHost) -> Bool { Set(host.pinnedKeys).isSuperset(of: link.hostKeys) }
            sameMachine = hosts.first(where: isSame)
            namesakes = self.namesakes(of: link.name).filter { !isSame($0) }
        }
        return PairingReview(
            link: link, outcome: outcome, sameMachine: sameMachine, namesakes: namesakes,
            strangers: link.addresses.filter { !$0.isInItsNetwork }, newNameInApprovals: newName, untrustedKeys: untrusted)
    }

    public func firstContact(_ presented: PresentedHostKey, for id: RemoteHost.ID) -> FirstContact {
        guard let host = hosts.first(where: { $0.id == id }) else { return .new }
        let pinned = hosts.filter { $0.id != id && !$0.pinnedKeys.isEmpty }
        if let same = pinned.first(where: { $0.pinnedKeys.contains(presented.fingerprint) }) { return .known(same) }
        if let other = pinned.first(where: { $0.answers(at: host.addresses, port: host.port) }) {
            return .contradicts(other)
        }
        return .new
    }

    func namesakes(of name: String) -> [RemoteHost] {
        let folded = Self.fold(name)
        return hosts.filter { Self.fold($0.name) == folded }
    }

    /// Letters and digits only, without case, accents and width: what the eye
    /// keeps of a name.
    private static func fold(_ name: String) -> String {
        let plain = name.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let kept = plain.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return kept.isEmpty ? plain : String(String.UnicodeScalarView(kept))
    }
}

extension RemoteHost {
    fileprivate func pinsAreDisjoint(with keys: [HostKeyFingerprint]) -> Bool {
        Set(pinnedKeys).isDisjoint(with: keys)
    }

    fileprivate func answers(at others: [HostAddress], port: Int) -> Bool {
        self.port == port
            && !Set(addresses.map { $0.host.lowercased() }).isDisjoint(with: others.map { $0.host.lowercased() })
    }
}
