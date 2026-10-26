// swift-tools-version: 6.0
import PackageDescription

// Builds LangPacks/ from the raw word counts in data/raw/ and measures the decision engine
// against held-out words (spec 9.2, 9.3). Shares the engine's two-set code, so the keys it
// counts are exactly the keys the app will see.
let package = Package(
    name: "langpack",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Packages/KeyboardItdaEngine")],
    targets: [
        .executableTarget(
            name: "langpack",
            dependencies: [.product(name: "KeyboardItdaEngine", package: "KeyboardItdaEngine")]
        )
    ]
)
