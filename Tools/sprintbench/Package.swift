// swift-tools-version: 6.0
import PackageDescription

// Command-line bench for the Mac. Runs the app's own analysis code on clips
// copied off the phone, so the pose bake-off and every later regression can
// be run from the terminal:
//
//     swift run sprintbench info  <clip>
//     swift run sprintbench still <clip> --out frame.png
//     swift run sprintbench pose  <clip> [--model yolo]
//     swift run sprintbench time  <clip> --marks marks.json
//     swift run sprintbench compare <clip>
//
// <clip> is a video file, or a clip folder holding video.mov.
let package = Package(
    name: "sprintbench",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(path: "../../Packages/SprintCore"),
        .package(path: "../../Packages/PoseKit"),
        .package(path: "../../Packages/AnalysisKit")
    ],
    targets: [
        .executableTarget(
            name: "sprintbench",
            dependencies: [
                .product(name: "SprintCore", package: "SprintCore"),
                .product(name: "PoseKit", package: "PoseKit"),
                .product(name: "AnalysisKit", package: "AnalysisKit")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
