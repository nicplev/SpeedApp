// swift-tools-version: 6.0
import PackageDescription

// Camera capture, recording and the stillness monitor.
//
// Swift 5 language mode for now: AVFoundation delegates and capture queues
// have not yet been through a strict-concurrency build. Move to Swift 6 mode
// once it compiles cleanly on a device.
let package = Package(
    name: "CaptureKit",
    platforms: [.iOS("26.0")],
    products: [
        .library(name: "CaptureKit", targets: ["CaptureKit"])
    ],
    dependencies: [
        .package(path: "../SprintCore")
    ],
    targets: [
        .target(
            name: "CaptureKit",
            dependencies: [.product(name: "SprintCore", package: "SprintCore")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
