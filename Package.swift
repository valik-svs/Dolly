// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Dolly",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Dolly", targets: ["Dolly"]),
        .executable(name: "DollyLauncher", targets: ["DollyLauncher"]),
    ],
    targets: [
        // Shared runtime config format: written by Dolly, read by the launcher.
        .target(name: "DollyShared"),
        // Tiny binary copied into every shortcut bundle as its main executable.
        .executableTarget(name: "DollyLauncher", dependencies: ["DollyShared"]),
        // Shortcut model, bundle builder and icon renderer (no UI).
        .target(name: "DollyCore", dependencies: ["DollyShared"]),
        // SwiftUI application.
        .executableTarget(name: "Dolly", dependencies: ["DollyCore", "DollyShared"]),
        .testTarget(name: "DollyCoreTests", dependencies: ["DollyCore", "DollyShared", "DollyLauncher"]),
    ]
)
