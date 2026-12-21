// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "BiliDesign",
    platforms: [
        .macOS(.v26),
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
