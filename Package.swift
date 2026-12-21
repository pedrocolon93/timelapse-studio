// swift-tools-version: 6.0
import PackageDescription

// TimelapseKit is plain Swift and builds anywhere Swift runs, Linux included.
// Everything else uses Apple frameworks (Core Image, AVFoundation, SwiftUI) and builds on macOS only.
var targets: [Target] = [
    .target(name: "TimelapseKit"),
    .testTarget(name: "TimelapseKitTests", dependencies: ["TimelapseKit"]),
]

// Library products let the Xcode project (project.yml) build the app from this package.
var products: [Product] = [.library(name: "TimelapseKit", targets: ["TimelapseKit"])]

#if os(macOS)
products += [
    .library(name: "TimelapseCore", targets: ["TimelapseCore"]),
    .library(name: "TimelapseControl", targets: ["TimelapseControl"]),
    .executable(name: "TimelapseStudio", targets: ["TimelapseStudio"]),
    .executable(name: "timelapse-mcp", targets: ["timelapse-mcp"]),
    .executable(name: "timelapse-bench", targets: ["timelapse-bench"]),
    .executable(name: "timelapse-eval", targets: ["timelapse-eval"]),
]
targets += [
    .target(name: "TimelapseCore", dependencies: ["TimelapseKit"]),
    .target(name: "TimelapseControl", dependencies: ["TimelapseKit"]),
    .executableTarget(name: "TimelapseStudio", dependencies: ["TimelapseCore", "TimelapseControl"]),
    .executableTarget(name: "timelapse-mcp", dependencies: ["TimelapseControl"]),
    .executableTarget(name: "timelapse-bench", dependencies: ["TimelapseCore"]),
    .executableTarget(name: "timelapse-eval", dependencies: ["TimelapseCore"]),
    .testTarget(name: "TimelapseCoreTests", dependencies: ["TimelapseCore"]),
    .testTarget(name: "TimelapseControlTests", dependencies: ["TimelapseControl"]),
    .testTarget(name: "TimelapseStudioTests", dependencies: ["TimelapseStudio", "TimelapseCore", "TimelapseControl"]),
]
#else
products += [.executable(name: "timelapse", targets: ["timelapse"])]
// The Linux command-line tool. Needs libturbojpeg (libturbojpeg0-dev) to build and ffmpeg to run.
targets += [
    .target(name: "TimelapseNative", linkerSettings: [.linkedLibrary("turbojpeg")]),
    .executableTarget(name: "timelapse", dependencies: ["TimelapseKit", "TimelapseNative"]),
]
#endif

let package = Package(
    name: "TimelapseStudio",
    platforms: [.macOS(.v15)],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx17
)
