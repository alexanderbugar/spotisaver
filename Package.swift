// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "SpotiSaver",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SpotiSaverCore", targets: ["SpotiSaverCore"]),
        .executable(name: "SpotiSaver", targets: ["SpotiSaverApp"])
    ],
    targets: [
        .target(
            name: "SpotiSaverCore",
            path: "Sources/SpotiSaverCore"
        ),
        .executableTarget(
            name: "SpotiSaverApp",
            dependencies: ["SpotiSaverCore"],
            path: "Sources/SpotiSaverApp"
        ),
        .testTarget(
            name: "SpotiSaverTests",
            dependencies: ["SpotiSaverCore", "SpotiSaverApp"],
            path: "Tests/SpotiSaverTests"
        )
    ]
)
