import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The key that approves, and nothing else: never the one the app logs in with.
/// It lives in the Secure Enclave, asks for Face ID or Touch ID at every use,
/// and is dead as soon as the set of faces or fingers on this device changes.
public struct ApprovalKey: Hashable, Sendable {
    /// The part only this device's Secure Enclave can use.
    private let handle: Data
    private let publicPoint: Data
    /// What the enrolled faces or fingers were when the key was made.
    private let biometry: Data?

    /// The line for `phone-access approver add`.
    public var publicKeyLine: String { "\(Self.algorithm) \(wireKey.base64EncodedString()) fleet-remote-approvals" }
    public var fingerprint: HostKeyFingerprint { HostKeyFingerprint(wireKey: wireKey) }

    /// How much of the fingerprint the Mac leaves out and asks for.
    public static let typedCharacters = 12
    public var typedPart: String { String(fingerprint.description.suffix(Self.typedCharacters)) }

    static let algorithm = "ecdsa-sha2-nistp256"

    /// The key as SSH writes it: three fields, each after its length.
    private var wireKey: Data { Self.wireKey(of: publicPoint) }

    static func wireKey(of point: Data) -> Data {
        [Data(algorithm.utf8), Data("nistp256".utf8), point].reduce(into: Data()) { wire, field in
            withUnsafeBytes(of: UInt32(field.count).bigEndian) { wire.append(contentsOf: $0) }
            wire.append(field)
        }
    }

    public enum Failure: Error, Hashable, Sendable, LocalizedError {
        /// The user said no, or iOS took the question away.
        case cancelled
        case lockedOut
        case noBiometry
        /// The faces or fingers on this device are not those it was made for.
        case biometryChanged
        case unusable(String)

        public var errorDescription: String? {
            switch self {
            case .cancelled: "Nothing was approved."
            case .lockedOut:
                "\(Biometry.name) is locked after too many tries. Lock this device, unlock it with its passcode and try again."
            case .noBiometry: "\(Biometry.name) is not set up or not allowed for this app. Approving needs it every time."
            case .biometryChanged:
                "\(Biometry.name) was changed on this device, so its approval key no longer works. Make a new key and enroll it on each Mac again."
            case .unusable(let detail):
                "The approval key could not sign (\(detail)). If this goes on, make a new key and enroll it on each Mac again."
            }
        }
    }

    // MARK: Making it

    static func make() throws -> ApprovalKey {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { throw Failure.noBiometry }
        let biometry = Biometry.enrolled
        #if targetEnvironment(simulator)
            // The simulator has no key that asks for a face ("not supported on
            // iOS Simulator", iOS 27.3), so `sign` asks. No device build
            // contains this.
            let key = P256.Signing.PrivateKey()
            return ApprovalKey(handle: key.rawRepresentation, publicPoint: key.publicKey.x963Representation, biometry: biometry)
        #else
            var error: Unmanaged<CFError>?
            guard
                let access = SecAccessControlCreateWithFlags(
                    nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &error)
            else {
                throw Failure.unusable(error?.takeRetainedValue().localizedDescription ?? "no access control")
            }
            do {
                let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
                return ApprovalKey(
                    handle: key.dataRepresentation, publicPoint: key.publicKey.x963Representation, biometry: biometry)
            } catch {
                throw Failure.unusable(error.localizedDescription)
            }
        #endif
    }

    // MARK: Using it

    /// Whether the faces or fingers are still those the key was made for, as
    /// far as can be told without using it. A large iOS update can also change
    /// what this compares, so only a signature that fails is proof.
    public var biometryLooksChanged: Bool { biometry != Biometry.enrolled }

    /// Asks for Face ID or Touch ID and signs. The context is made here and
    /// thrown away here, so that one look at the camera never counts twice.
    /// - Parameter reason: shown under the question.
    public func sign(_ message: Data, reason: String) async throws(Failure) -> Data {
        let context = LAContext()
        // The passcode is no way around it.
        context.localizedFallbackTitle = ""
        context.localizedReason = reason
        context.touchIDAuthenticationAllowableReuseDuration = 0
        return try await sign(message, in: context)
    }

    func sign(_ message: Data, in asking: LAContext) async throws(Failure) -> Data {
        let asked = Question(context: asking)
        defer { asked.context.invalidate() }
        let result: Result<Data, any Error> = await withTaskCancellationHandler {
            #if targetEnvironment(simulator)
                do {
                    try await asked.context.evaluatePolicy(
                        .deviceOwnerAuthenticationWithBiometrics, localizedReason: asked.context.localizedReason)
                } catch { return .failure(error) }
            #endif
            return await withCheckedContinuation { continuation in
                // It waits for the face on the thread that asks.
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: Result { try signature(of: message, in: asked.context) })
                }
            }
        } onCancel: {
            asked.context.invalidate()
        }
        switch result {
        case .success(let signature): return signature
        case .failure(let error): throw Failure(signing: error, biometryLooksChanged: biometryLooksChanged)
        }
    }

    /// The SDK does not call LAContext Sendable. Taking a question back from
    /// another thread, while one waits for the answer, is what `invalidate` is
    /// for, and nothing else is shared.
    private struct Question: @unchecked Sendable { let context: LAContext }

    private func signature(of message: Data, in context: LAContext) throws -> Data {
        #if targetEnvironment(simulator)
            return try P256.Signing.PrivateKey(rawRepresentation: handle).signature(for: message).derRepresentation
        #else
            return try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: handle, authenticationContext: context)
                .signature(for: message).derRepresentation
        #endif
    }

    /// Signs something that no Mac would take for an approval, to learn whether
    /// the key still works. A key that does is the user's own, whatever changed
    /// around it.
    /// - Returns: the key with what is enrolled now.
    func proven() async throws(Failure) -> ApprovalKey {
        let message = Data("fleet-remote key check \(UUID())".utf8)
        let signature = try await sign(message, reason: "Check that this device's approval key still works")
        guard let key = try? P256.Signing.PublicKey(x963Representation: publicPoint),
            let parsed = try? P256.Signing.ECDSASignature(derRepresentation: signature), key.isValidSignature(parsed, for: message)
        else { throw .unusable("its signature is wrong") }
        return ApprovalKey(handle: handle, publicPoint: publicPoint, biometry: Biometry.enrolled)
    }
}

extension ApprovalKey: Codable {}

extension ApprovalKey.Failure {
    init(signing error: any Error, biometryLooksChanged: Bool) {
        // CryptoKit hands some of them on inside others.
        var next: NSError? = error as NSError
        while let error = next {
            if error.domain == LAError.errorDomain {
                switch LAError.Code(rawValue: error.code) {
                case .userCancel, .systemCancel, .appCancel, .userFallback, .invalidContext, .notInteractive:
                    self = .cancelled
                    return
                case .biometryLockout:
                    self = .lockedOut
                    return
                case .biometryNotEnrolled, .biometryNotAvailable, .passcodeNotSet:
                    self = .noBiometry
                    return
                // A face that was not recognised three times.
                case .authenticationFailed where !biometryLooksChanged:
                    self = .cancelled
                    return
                default: break
                }
            }
            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        // By number too: iOS has many of these, and its words tell few apart.
        let (last, words) = (error as NSError, error.localizedDescription)
        self = biometryLooksChanged ? .biometryChanged : .unusable("\(words) \(last.domain) \(last.code)")
    }
}

/// Face ID or Touch ID, whichever this device has.
public enum Biometry {
    public static var name: String {
        switch kind {
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        default: "Face ID"
        }
    }

    public static var symbol: String {
        switch kind {
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: "faceid"
        }
    }

    private static var kind: LABiometryType {
        let context = LAContext()
        // The kind is known only after this question.
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.biometryType
    }

    /// Changes with the set of enrolled faces or fingers. `nil` when none is.
    static var enrolled: Data? { LAContext().domainState.biometry.stateHash }
}

public struct ApprovalKeyStore: Sendable {
    private let storage: any SecretStorage

    public init(
        storage: any SecretStorage = KeychainStorage(
            service: "io.github.ayush5harma.FleetRemote.approval-key", account: "sudo")
    ) {
        self.storage = storage
    }

    /// `nil` when none was made yet. Unlike the login key it is made only when
    /// the user asks for it.
    public func load() throws -> ApprovalKey? {
        guard let data = try storage.read() else { return nil }
        do { return try JSONDecoder().decode(ApprovalKey.self, from: data) } catch {
            throw ApprovalKey.Failure.unusable("it could not be read")
        }
    }

    /// Makes a new one in place of any there is.
    public func make() throws -> ApprovalKey {
        let key = try ApprovalKey.make()
        try save(key)
        return key
    }

    /// Uses the key once and keeps note of what is enrolled now.
    public func check(_ key: ApprovalKey) async throws -> ApprovalKey {
        let proven = try await key.proven()
        try save(proven)
        return proven
    }

    public func delete() throws { try storage.delete() }

    private func save(_ key: ApprovalKey) throws {
        let data = try JSONEncoder().encode(key)
        try storage.delete()
        try storage.write(data)
    }
}
