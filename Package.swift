// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LingoVaultCore",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "LingoVaultCore",
            targets: ["LingoVaultCore"]
        ),
    ],
    targets: [
        .target(
            name: "LingoVaultCore",
            path: "Sources/LingoVaultCore"
        ),
        .testTarget(
            name: "LingoVaultCoreTests",
            dependencies: ["LingoVaultCore"],
            path: "Tests/LingoVaultCoreTests"
        ),
    ]
)
