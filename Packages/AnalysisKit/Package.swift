// swift-tools-version: 6.0
import PackageDescription

// Runs a recorded clip through a pose model and the measurement core.
//
// Swift 5 language mode for now, for the same reason as CaptureKit.
let package = Package(
    name: "AnalysisKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "AnalysisKit", targets: ["AnalysisKit"])
    ],
    dependencies: [
        .package(path: "../SprintCore"),
        .package(path: "../PoseKit")
    ],
    targets: [
        .target(
            name: "AnalysisKit",
            dependencies: [
                .product(name: "SprintCore", package: "SprintCore"),
                .product(name: "PoseKit", package: "PoseKit")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
