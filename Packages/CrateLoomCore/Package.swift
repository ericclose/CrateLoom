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
        .library(
            name: "CrateLoomUI",
            targets: ["CrateLoomUI"]
        ),
    ],
    targets: [
        .target(
            name: "CrateLoomCore"
        ),
        .target(
            name: "CrateLoomUI",
            dependencies: ["CrateLoomCore"]
        ),
        .testTarget(
            name: "CrateLoomCoreTests",
            dependencies: ["CrateLoomCore"]
        ),
    ]
)
