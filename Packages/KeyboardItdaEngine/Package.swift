// swift-tools-version: 6.0
import PackageDescription

// The engine has no OS dependency (not even Foundation) so it can be tested with
// `swift test` alone and ported to Windows without dragging macOS APIs along.
let package = Package(
    name: "KeyboardItdaEngine",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KeyboardItdaEngine", targets: ["KeyboardItdaEngine"])
    ],
    targets: [
        .target(name: "KeyboardItdaEngine", path: "Sources"),
        .testTarget(
            name: "KeyboardItdaEngineTests",
            dependencies: ["KeyboardItdaEngine"],
            path: "Tests"
        )
    ]
)
