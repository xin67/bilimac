// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "BiliAPI",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "BiliAPI",
            targets: ["BiliAPI"]
        ),
    ],
    dependencies: [
        .package(path: "../BiliWire"),
    ],
    targets: [
        .target(
            name: "BiliAPI",
            dependencies: [
                .product(name: "BiliWire", package: "BiliWire"),
            ]
        ),
        .testTarget(
            name: "BiliAPITests",
            dependencies: ["BiliAPI"],
            resources: [
                .copy("Fixtures"),
            ]
        ),
    ]
)
