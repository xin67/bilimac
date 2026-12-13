// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "BiliMedia",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "BiliMedia",
            targets: ["BiliMedia"]
        ),
    ],
    targets: [
        .target(
            name: "BiliMedia"
        ),
        .testTarget(
            name: "BiliMediaTests",
            dependencies: ["BiliMedia"]
        ),
    ]
)
