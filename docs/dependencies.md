# Dependencies

Every version is exact. Changing one is a change to review, because this app
holds a key that opens your Mac. The full set, with revisions, is in
`FleetRemoteKit/Package.resolved` (the package) and `App/Package.resolved` (the
app).

| Package | Version | Used for |
| --- | --- | --- |
| [swift-nio-ssh](https://github.com/apple/swift-nio-ssh) | 0.15.5 | SSH |
| [swift-nio](https://github.com/apple/swift-nio) | 2.106.1 | What swift-nio-ssh is built on |
| [swift-nio-transport-services](https://github.com/apple/swift-nio-transport-services) | 1.28.1 | NIO on Network.framework, Apple's networking on iOS |
| [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) | 1.99.6 | The terminal view |

All are open source: Apache 2.0 for Apple's, MIT for SwiftTerm.

## swift-nio-ssh and not Citadel

[Citadel](https://github.com/orlandos-nl/Citadel) 0.12.1 is a friendlier layer
over the same library, and it does have commands, a PTY with window-change and a
host key hook. Three things decided against it:

- Its `Package.swift` depends on a personal fork of swift-nio-ssh
  (`Wellz26/swift-nio-ssh`, 0.3.x), not on Apple's current releases. For the
  code that does the cryptography that is one more party to trust, and security
  fixes arrive later.
- Its key authentication takes a `P256.Signing.PrivateKey`, a key in memory.
  Apple's `NIOSSHPrivateKey(secureEnclaveP256Key:)` takes a key that never
  leaves the Secure Enclave.
- This app needs little: one command, one terminal. That is one file,
  `NIOSSHConnector.swift`, behind the `SSHConnector` protocol.

What was read, on 28 December 2026: Citadel's README, API reference and
`Package.swift`; in swift-nio-ssh 0.15.5, the documentation catalogue
(`Docs.docc/index.md`), the example client (`Sources/NIOSSHClient`),
`NIOSSHPrivateKey.swift` and `ChildChannelUserEvents.swift`.

swift-nio-ssh supports Ed25519 and ECDSA host keys and AES-GCM, not RSA host
keys. OpenSSH offers all of these unless it was configured not to.

## SwiftTerm 1.99.6

1.99.x is the series that leads to 2.0 and the newest release; its documentation
is what `GettingStarted.md`, `SSHIntegration.md` and `MigratingFrom1To2.md` in
the repository describe. It includes a build plugin, which is why command line
builds pass `-skipPackagePluginValidation` and Xcode asks you once to trust it.
SwiftTerm also resolves swift-argument-parser, swift-png and h; on iOS none of
them is linked into the app.

## XcodeGen

The Xcode project is generated from `project.yml` by
[XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.44.1. It is a build tool, not
part of the app.
