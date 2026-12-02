// swift-tools-version: 6.0
import PackageDescription

// Pose models behind one protocol. Apple Vision is built in. An Ultralytics
// YOLO pose model can be chosen instead once its file is added to the app. A
// model with heel and toe points (MediaPipe or RTMPose) is added here after
// the Phase 0 bake-off picks one.
//
// Swift 5 language mode for now: Vision and Core Video types cross
// concurrency boundaries here, and this code has not yet been through a
// strict-concurrency build. Move to Swift 6 mode once it compiles cleanly.
let package = Package(
    name: "PoseKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "PoseKit", targets: ["PoseKit"])
    ],
    dependencies: [
        .package(path: "../SprintCore")
    ],
    targets: [
        .target(
            name: "PoseKit",
            dependencies: [.product(name: "SprintCore", package: "SprintCore")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Runs on the Mac: `swift test`. Checks how YOLO's output is read
        // and how a crop is drawn for it, without needing a model file.
        .testTarget(
            name: "PoseKitTests",
            dependencies: [
                "PoseKit",
                .product(name: "SprintCore", package: "SprintCore")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
