// swift-tools-version: 6.0
import PackageDescription

// The measurement core. Pure Swift and Foundation only, so it builds and
// tests on a Mac from the command line (`swift test`) without a device.
let package = Package(
    name: "SprintCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SprintCore", targets: ["SprintCore"])
    ],
    targets: [
        .target(name: "SprintCore"),
        .testTarget(name: "SprintCoreTests", dependencies: ["SprintCore"])
    ]
)
