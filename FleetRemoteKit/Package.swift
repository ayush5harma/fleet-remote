// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FleetRemoteKit",
    // macOS is here so the whole package, SSH included, is tested with
    // `swift test` and no simulator.
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [
        .library(name: "FleetRemoteKit", targets: ["FleetRemoteKit"])
    ],
    // Exact on purpose: this code holds a key that opens the user's Mac, so a
    // dependency changes only when somebody changes it here.
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio-ssh.git", exact: "0.15.5"),
        .package(url: "https://github.com/apple/swift-nio.git", exact: "2.106.1"),
        .package(url: "https://github.com/apple/swift-nio-transport-services.git", exact: "1.28.1"),
    ],
    targets: [
        .target(
            name: "FleetRemoteKit",
            dependencies: [
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOTransportServices", package: "swift-nio-transport-services"),
            ]
        ),
        .testTarget(name: "FleetRemoteKitTests", dependencies: ["FleetRemoteKit"]),
    ],
    swiftLanguageModes: [.v6]
)
