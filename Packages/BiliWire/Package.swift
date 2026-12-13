// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "BiliWire",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "BiliWire",
            targets: ["BiliWire"]
        ),
    ],
    targets: [
        .target(
            name: "BiliWire",
            linkerSettings: [
                .linkedLibrary("z"),
            ]
        ),
        .testTarget(
            name: "BiliWireTests",
            dependencies: ["BiliWire"]
        ),
    ]
)
