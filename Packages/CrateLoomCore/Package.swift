// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CrateLoomCore",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "CrateLoomCore",
            targets: ["CrateLoomCore"]
        ),
    ],
    targets: [
        .target(
            name: "CrateLoomCore"
        ),
        .testTarget(
            name: "CrateLoomCoreTests",
            dependencies: ["CrateLoomCore"]
        ),
    ]
)
