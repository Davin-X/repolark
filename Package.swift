// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Repolark",
    platforms: [.macOS(.v14)],
    targets: [
        // Model and rules. No UI, no network, no service-specific code.
        .target(name: "RepolarkCore"),
        .executableTarget(name: "Repolark", dependencies: ["RepolarkCore"]),
        .testTarget(name: "RepolarkCoreTests", dependencies: ["RepolarkCore"]),
    ]
)
