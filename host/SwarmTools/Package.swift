// swift-tools-version:6.0
import PackageDescription

// The commands Swarm puts on each Mac it reaches: `swarm`, which agents use for sessions, and
// `swarm-push`, which Claude Code's hooks run to push to your phone. scripts/build.sh builds
// them universal (arm64 and x86_64) into the app, and HostKit uploads them to macOS hosts.
let package = Package(
    name: "SwarmTools",
    // Hosts can run an older macOS than the app: the tools need only Foundation and CryptoKit.
    platforms: [.macOS(.v12)],
    products: [
        .executable(name: "swarm", targets: ["swarm"]),
        .executable(name: "swarm-push", targets: ["swarm-push"]),
    ],
    targets: [
        .target(name: "SwarmHost"),
        .executableTarget(name: "swarm", dependencies: ["SwarmHost"]),
        .executableTarget(name: "swarm-push", dependencies: ["SwarmHost"]),
        .testTarget(name: "SwarmHostTests", dependencies: ["SwarmHost"]),
    ],
    swiftLanguageModes: [.v5]
)
