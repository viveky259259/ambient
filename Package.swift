// swift-tools-version:6.0
import PackageDescription

// Ambient's libraries are layered (docs/superpowers/specs/2026-11-13-modular-packages-design.md): AmbientBase holds
// utilities, AmbientContracts the vocabulary every module shares, and AmbientCore the rest, until it's split further.
let package = Package(
    name: "Ambient",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ambient", targets: ["ambient"]),
        .executable(name: "AmbientApp", targets: ["AmbientApp"]),
        .library(name: "AmbientBase", targets: ["AmbientBase"]),
        .library(name: "AmbientContracts", targets: ["AmbientContracts"]),
        .library(name: "AmbientCore", targets: ["AmbientCore"]),
        .library(name: "AmbientHistory", targets: ["AmbientHistory"]),
        .library(name: "AmbientShareDrop", targets: ["AmbientShareDrop"]),
        // The Share menu's extension. scripts/build-app.sh bundles it as Ambient.app/Contents/PlugIns/AmbientShare.appex.
        .executable(name: "AmbientShare", targets: ["AmbientShareExtension"]),
    ],
    targets: [
        .target(
            name: "AmbientBase",
            linkerSettings: [.linkedFramework("Security")]
        ),
        .target(name: "AmbientContracts", dependencies: ["AmbientBase"]),
        .target(name: "AmbientCore", dependencies: ["AmbientBase", "AmbientContracts"]),
        // A public feature: finished agent chats, stored, indexed and asked about. It uses only the shared layers.
        .target(
            name: "AmbientHistory",
            dependencies: ["AmbientBase", "AmbientContracts"],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // How the Share menu's extension hands what was shared to the app. Foundation only, so the extension stays small.
        .target(name: "AmbientShareDrop"),
        .executableTarget(
            name: "AmbientShareExtension",
            dependencies: ["AmbientShareDrop"],
            swiftSettings: [.swiftLanguageMode(.v5), .unsafeFlags(["-application-extension"])],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-application_extension"])]
        ),
        .executableTarget(name: "ambient", dependencies: ["AmbientCore", "AmbientHistory"]),
        .executableTarget(
            name: "AmbientApp",
            dependencies: ["AmbientCore", "AmbientHistory", "AmbientShareDrop"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "AmbientBaseTests", dependencies: ["AmbientBase"]),
        .testTarget(name: "AmbientShareDropTests", dependencies: ["AmbientShareDrop"]),
        // Fixtures/ holds golden files, read by path rather than as resources.
        .testTarget(name: "AmbientContractsTests", dependencies: ["AmbientContracts"], exclude: ["Fixtures"]),
        // Fixtures/ holds golden files, read by path rather than as resources.
        .testTarget(name: "AmbientCoreTests", dependencies: ["AmbientCore"], exclude: ["Fixtures"]),
        // Fixtures/ holds golden files, read by path rather than as resources.
        .testTarget(name: "AmbientHistoryTests", dependencies: ["AmbientHistory", "AmbientBase"], exclude: ["Fixtures"]),
        // The CLI's own parsing: `ambient mcp`'s JSON-RPC and tools, `ambient task model`'s arguments, and
        // `ambient history` end to end against a folder store.
        .testTarget(name: "AmbientCLITests", dependencies: ["ambient", "AmbientHistory"]),
        // The app's view models and the logic behind its views, without a window server. See docs/testing/QA-TEST-PLAN.md.
        .testTarget(
            name: "AmbientAppTests",
            dependencies: ["AmbientApp", "AmbientHistory"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ],
    // The libraries and the CLI build in Swift 6 mode; the AppKit app opts into 5 above.
    swiftLanguageModes: [.v5, .v6]
)
