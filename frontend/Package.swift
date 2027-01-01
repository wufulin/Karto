// swift-tools-version: 6.0
import PackageDescription

// Four-layer architecture enforced by KartoCoreTests and tools/ci_check.py:
//   1. KartoCore     — Foundation (+ CryptoKit) only; never imports SwiftUI or AppKit
//   2. KartoModel    — @MainActor stores (KartoCore only); never imports SwiftUI or AppKit
//   3. KartoLauncher — Reusable SwiftUI components (KartoModel, KartoCore)
//   4. KartoApp      — macOS executable target (KartoLauncher, KartoModel, KartoCore)
let package = Package(
    name: "Karto",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KartoCore", targets: ["KartoCore"]),
        .library(name: "KartoModel", targets: ["KartoModel"]),
        .library(name: "KartoLauncher", targets: ["KartoLauncher"]),
        .executable(name: "KartoApp", targets: ["KartoApp"]),
    ],
    targets: [
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15"
        ),
        .target(
            name: "KartoCore",
            path: "Sources/KartoCore",
            resources: [
                .process("Resources"),
            ]
        ),
        .target(
            name: "KartoModel",
            dependencies: ["KartoCore"],
            path: "Sources/KartoModel"
        ),
        .target(
            name: "KartoLauncher",
            dependencies: ["KartoModel", "KartoCore"],
            path: "Sources/KartoLauncher",
            resources: [
                .process("Resources"),
            ]
        ),
        .executableTarget(
            name: "KartoApp",
            dependencies: ["KartoLauncher", "KartoModel", "KartoCore", "Sparkle"],
            path: "Sources/KartoApp",
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(
            name: "KartoAppTests",
            dependencies: ["KartoApp", "KartoCore", "KartoModel"],
            path: "Tests/KartoAppTests"
        ),
        .testTarget(
            name: "KartoCoreTests",
            dependencies: ["KartoCore"],
            path: "Tests/KartoCoreTests"
        ),
        .testTarget(
            name: "KartoModelTests",
            dependencies: ["KartoModel", "KartoCore"],
            path: "Tests/KartoModelTests"
        ),
        .testTarget(
            name: "KartoLauncherTests",
            dependencies: ["KartoLauncher", "KartoModel", "KartoCore"],
            path: "Tests/KartoLauncherTests"
        ),
    ]
)
