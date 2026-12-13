// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "BiliMac",
    platforms: [
        .macOS(.v14),
    ],
    dependencies: [
        .package(path: "Packages/BiliWire"),
        .package(path: "Packages/BiliAPI"),
        .package(path: "Packages/BiliMedia"),
        .package(path: "Packages/BiliDesign"),
    ],
    targets: [
        .executableTarget(
            name: "BiliMacApp",
            dependencies: [
                .product(name: "BiliWire", package: "BiliWire"),
                .product(name: "BiliAPI", package: "BiliAPI"),
                .product(name: "BiliMedia", package: "BiliMedia"),
                .product(name: "BiliDesign", package: "BiliDesign"),
            ],
            path: "App"
        ),
    ]
)
