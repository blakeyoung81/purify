// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Purify",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CBulk"),
        .target(name: "PurifyCore", dependencies: ["CBulk"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Purify", dependencies: ["PurifyCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "purify-cli", dependencies: ["PurifyCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "PurifyCoreTests", dependencies: ["PurifyCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
