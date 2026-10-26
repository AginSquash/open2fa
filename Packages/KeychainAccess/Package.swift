// swift-tools-version:5.9
// KeychainAccess 4.2.2 (kishikawakatsumi), vendored.
// The upstream package sets an unsafe linker flag that Xcode 26 rejects for remote packages.
// That flag only marks the library as not an app extension. This app is not an extension.

import PackageDescription

let package = Package(
    name: "KeychainAccess",
    platforms: [
        .iOS(.v17),
        .macCatalyst(.v17)
    ],
    products: [
        .library(name: "KeychainAccess", targets: ["KeychainAccess"])
    ],
    targets: [
        .target(name: "KeychainAccess", path: "Lib/KeychainAccess")
    ]
)
