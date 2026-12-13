// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "BiliDesign",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "BiliDesign",
            targets: ["BiliDesign"]
        ),
    ],
    targets: [
        .target(
            name: "BiliDesign"
        ),
    ]
)
