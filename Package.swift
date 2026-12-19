// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IPodSync",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "IPodCore", targets: ["IPodCore"]),
        .library(name: "SpotifyAudioKit", targets: ["SpotifyAudioKit"]),
        .executable(name: "IPodSync", targets: ["IPodSync"]),
        .executable(name: "ipodsync-cli", targets: ["ipodsync-cli"]),
    ],
    targets: [
        .target(
            name: "IPodCore",
            path: "Sources/IPodCore"
        ),
        .target(
            name: "SpotifyAudioKit",
            path: "Sources/SpotifyAudioKit"
        ),
        .executableTarget(
            name: "IPodSync",
            dependencies: ["IPodCore", "SpotifyAudioKit"],
            path: "Sources/IPodSync"
        ),
        .executableTarget(
            name: "ipodsync-cli",
            dependencies: ["IPodCore", "SpotifyAudioKit"],
            path: "Sources/ipodsync-cli"
        ),
        .testTarget(
            name: "IPodCoreTests",
            dependencies: ["IPodCore"],
            path: "Tests/IPodCoreTests"
        ),
        .testTarget(
            name: "SpotifyAudioKitTests",
            dependencies: ["SpotifyAudioKit"],
            path: "Tests/SpotifyAudioKitTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
