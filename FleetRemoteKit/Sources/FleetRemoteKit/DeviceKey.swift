import CryptoKit
import Foundation
import NIOSSH
import Security

/// The key this device proves itself with. Only the public half can be read
/// out of this type.
public struct DeviceKey: Sendable {
    public enum Kind: String, Sendable, Codable {
        /// The private key exists only inside the Secure Enclave; what is stored
        /// is a wrapped handle no other device can use.
        case secureEnclaveP256
        /// For devices and simulators without a Secure Enclave.
        case ed25519
    }

    private enum Backing: Sendable {
        case enclave(SecureEnclave.P256.Signing.PrivateKey)
        case software(Curve25519.Signing.PrivateKey)
    }

    private let backing: Backing

    public var kind: Kind {
        switch backing {
        case .enclave: .secureEnclaveP256
        case .software: .ed25519
        }
    }

    /// The line for `authorized_keys`.
    public var authorizedKeysLine: String {
        String(openSSHPublicKey: nioKey.publicKey) + " fleet-remote"
    }

    public var fingerprint: String {
        PresentedHostKey(openSSH: authorizedKeysLine)?.fingerprint.description ?? ""
    }

    var nioKey: NIOSSHPrivateKey {
        switch backing {
        case .enclave(let key): NIOSSHPrivateKey(secureEnclaveP256Key: key)
        case .software(let key): NIOSSHPrivateKey(ed25519Key: key)
        }
    }

    public static func generate(preferSecureEnclave: Bool = true) throws -> DeviceKey {
        guard preferSecureEnclave, SecureEnclave.isAvailable else {
            return DeviceKey(backing: .software(Curve25519.Signing.PrivateKey()))
        }
        var error: Unmanaged<CFError>?
        guard
            let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .privateKeyUsage, &error)
        else {
            throw error?.takeRetainedValue() ?? DeviceKeyStore.Failure.unusable as any Error
        }
        return DeviceKey(backing: .enclave(try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)))
    }

    /// What the keychain holds: a kind byte, then the key's representation.
    var stored: Data {
        switch backing {
        case .enclave(let key): Data([1]) + key.dataRepresentation
        case .software(let key): Data([2]) + key.rawRepresentation
        }
    }

    init(stored: Data) throws {
        let body = Data(stored.dropFirst())
        switch stored.first {
        case 1: backing = .enclave(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: body))
        case 2: backing = .software(try Curve25519.Signing.PrivateKey(rawRepresentation: body))
        default: throw DeviceKeyStore.Failure.unusable
        }
    }

    private init(backing: Backing) {
        self.backing = backing
    }
}

/// Where the bytes live; tests use memory instead of the keychain.
public protocol SecretStorage: Sendable {
    func read() throws -> Data?
    func write(_ data: Data) throws
    func delete() throws
}

public struct DeviceKeyStore: Sendable {
    public enum Failure: Error, Hashable, LocalizedError {
        case keychain(OSStatus)
        case unusable

        public var errorDescription: String? {
            switch self {
            case .keychain(let status):
                "This device's key could not be read from the keychain (error \(status)). Unlock the device and try again."
            case .unusable: "The stored key cannot be used on this device. Reset the key in Settings and add it again on each host."
            }
        }
    }

    private let storage: any SecretStorage

    public init(storage: any SecretStorage = KeychainStorage()) {
        self.storage = storage
    }

    /// Creates a key only when there is none. A key that cannot be read is an
    /// error: replacing it silently would lock the user out of every host with
    /// no explanation.
    public func loadOrCreate() throws -> DeviceKey {
        if let data = try storage.read() {
            do { return try DeviceKey(stored: data) } catch { throw Failure.unusable }
        }
        return try replace()
    }

    public func replace() throws -> DeviceKey {
        let key = try DeviceKey.generate()
        try storage.delete()
        try storage.write(key.stored)
        return key
    }
}

public struct KeychainStorage: SecretStorage {
    private let service: String
    private let account: String

    public init(service: String = "io.github.ayush5harma.FleetRemote.device-key", account: String = "ssh") {
        self.service = service
        self.account = account
    }

    private var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
            kSecUseDataProtectionKeychain: true,
        ]
    }

    public func read() throws -> Data? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(
            query.merging([kSecReturnData: true]) { _, new in new } as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw DeviceKeyStore.Failure.keychain(status) }
        return data
    }

    public func write(_ data: Data) throws {
        // ThisDeviceOnly keeps the item out of backups and device transfers, and
        // synchronizable false keeps it out of iCloud Keychain.
        let item = query.merging([
            kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrSynchronizable: false,
        ]) { _, new in new }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw DeviceKeyStore.Failure.keychain(status) }
    }

    public func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DeviceKeyStore.Failure.keychain(status)
        }
    }
}
