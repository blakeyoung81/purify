// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Tidemark",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CBulk"),
        .target(name: "TidemarkCore", dependencies: ["CBulk"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Tidemark", dependencies: ["TidemarkCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "tidemark-cli", dependencies: ["TidemarkCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "TidemarkCoreTests", dependencies: ["TidemarkCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
