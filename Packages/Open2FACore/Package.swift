// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "Open2FACore",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17),
        .macCatalyst(.v17),
        // Host platform so `swift test` runs without a simulator.
        .macOS(.v14)
    ],
    products: [
        .library(name: "Open2FACore", targets: ["Open2FACore"])
    ],
    dependencies: [
        .package(url: "https://github.com/krzyzanowskim/CryptoSwift.git", from: "1.8.2")
    ],
    targets: [
        .target(
            name: "Open2FACore",
            dependencies: ["CryptoSwift"],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "Open2FACoreTests",
            dependencies: ["Open2FACore"],
            resources: [.copy("Fixtures")]
        )
    ]
)
