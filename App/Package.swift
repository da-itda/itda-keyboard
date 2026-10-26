// swift-tools-version: 6.0
import PackageDescription

// The menu bar app. Built into a signed .app by Tools/build_app.py, never run bare:
// macOS ties the Accessibility and Input Monitoring grants to the bundle's signature.
let package = Package(
    name: "KeyboardItdaApp",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../Packages/KeyboardItdaEngine")
    ],
    targets: [
        .executableTarget(
            name: "keyboard-itda",
            dependencies: [.product(name: "KeyboardItdaEngine", package: "KeyboardItdaEngine")],
            path: "Sources",
            // The event tap is a C callback on the main run loop; Swift 5 mode keeps that
            // bridge readable while the engine stays in Swift 6 mode.
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("Carbon")]
        )
    ]
)
