// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Hineni",
    platforms: [
        .iOS(.v16),
        .macOS(.v14),
    ],
    products: [
        // An xtool project must contain exactly one library product representing the app.
        .library(
            name: "Hineni",
            targets: ["Hineni"]
        ),
    ],
    targets: [
        .target(
            name: "HineniCore",
            path: "Sources/HineniCore"
        ),
        .target(
            name: "Hineni",
            dependencies: ["HineniCore"],
            path: "Sources/Hineni",
            // FacePage is copied from ../dist-face (npm run build:face).
            resources: [.process("Resources"), .copy("FacePage")]
        ),
        .testTarget(
            name: "HineniCoreTests",
            dependencies: ["HineniCore"],
            path: "Tests/HineniCoreTests"
        ),
    ]
)
