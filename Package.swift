// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BookEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "BookEngine", targets: ["BookEngine"])],
    targets: [
        .target(name: "BookEngine", resources: [.copy("Shaders")]),
        .testTarget(name: "BookEngineTests", dependencies: ["BookEngine"])
    ]
)
