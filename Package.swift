// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Repolark",
    platforms: [.macOS(.v14)],
    targets: [
        // Model and rules. No UI, no network, no service-specific code.
        .target(name: "RepolarkCore"),
        .target(name: "RepolarkGitHub", dependencies: ["RepolarkCore"]),
        .executableTarget(name: "Repolark", dependencies: ["RepolarkCore", "RepolarkGitHub"]),
        .testTarget(name: "RepolarkCoreTests", dependencies: ["RepolarkCore"]),
        .testTarget(name: "RepolarkGitHubTests", dependencies: ["RepolarkGitHub"]),
    ]
)
