// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TimelapseStudio",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "TimelapseCore"),
        .executableTarget(name: "timelapse-bench", dependencies: ["TimelapseCore"]),
        .testTarget(name: "TimelapseCoreTests", dependencies: ["TimelapseCore"]),
    ],
    swiftLanguageModes: [.v5]
)
