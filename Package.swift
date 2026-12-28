// swift-tools-version:6.0
import PackageDescription

// PURIFY_STORE=1 builds the edition for the Mac App Store. It runs in Apple's sandbox and leaves out what the sandbox forbids.
let settings: [SwiftSetting] = [.swiftLanguageMode(.v5)] + (Context.environment["PURIFY_STORE"] == "1" ? [.define("STORE")] : [])

let package = Package(
    name: "Purify",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CBulk"),
        .target(name: "PurifyCore", dependencies: ["CBulk"], swiftSettings: settings),
        .executableTarget(name: "Purify", dependencies: ["PurifyCore"], swiftSettings: settings),
        .executableTarget(name: "purify-cli", dependencies: ["PurifyCore"], swiftSettings: settings),
        .testTarget(name: "PurifyCoreTests", dependencies: ["PurifyCore"], swiftSettings: settings),
    ]
)
