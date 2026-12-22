// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "AsuraNotch",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "AsuraNotchCore",
            targets: ["AsuraNotchCore"]
        ),
        .executable(
            name: "AsuraNotchHooks",
            targets: ["AsuraNotchHooks"]
        ),
        .executable(
            name: "AsuraNotchSetup",
            targets: ["AsuraNotchSetup"]
        ),
        .executable(
            name: "AsuraNotchApp",
            targets: ["AsuraNotchApp"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/gonzalezreal/swift-markdown-ui", from: "2.4.1"),
    ],
    targets: [
        .target(
            name: "AsuraNotchCore"
        ),
        .executableTarget(
            name: "AsuraNotchHooks",
            dependencies: ["AsuraNotchCore"]
        ),
        .executableTarget(
            name: "AsuraNotchSetup",
            dependencies: ["AsuraNotchCore"]
        ),
        .executableTarget(
            name: "AsuraNotchApp",
            dependencies: [
                "AsuraNotchCore",
                .product(name: "MarkdownUI", package: "swift-markdown-ui"),
            ],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "AsuraNotchCoreTests",
            dependencies: ["AsuraNotchCore"]
        ),
        .testTarget(
            name: "AsuraNotchAppTests",
            dependencies: ["AsuraNotchApp", "AsuraNotchCore"]
        ),
    ]
)
