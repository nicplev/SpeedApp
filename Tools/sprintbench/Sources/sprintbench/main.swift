import AnalysisKit
import CoreGraphics
import Foundation
import ImageIO
import PoseKit
import SprintCore
import UniformTypeIdentifiers

// sprintbench: the app's analysis code, run on the Mac against clips copied
// off the phone. See Package.swift for the commands.

struct BenchError: Error, CustomStringConvertible {
    let description: String
}

/// Arguments after the command: positional values, and `--name value` pairs.
struct Arguments {
    var positional: [String] = []
    var options: [String: String] = [:]

    init(_ raw: [String]) throws {
        var index = 0
        while index < raw.count {
            let item = raw[index]
            if item.hasPrefix("--") {
                guard index + 1 < raw.count else {
                    throw BenchError(description: "\(item) needs a value")
                }
                options[String(item.dropFirst(2))] = raw[index + 1]
                index += 2
            } else {
                positional.append(item)
                index += 1
            }
        }
    }

    func double(_ name: String) throws -> Double? {
        guard let text = options[name] else {
            return nil
        }
        guard let value = Double(text) else {
            throw BenchError(description: "--\(name) needs a number, got \(text)")
        }
        return value
    }
}

/// A clip on disk: the video, and the folder the app saved beside it.
struct Clip {
    let video: URL
    let folder: URL

    init(path: String) throws {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw BenchError(description: "Nothing at \(url.path)")
        }
        if isDirectory.boolValue {
            folder = url
            video = url.appendingPathComponent("video.mov")
            guard FileManager.default.fileExists(atPath: video.path) else {
                throw BenchError(description: "No video.mov in \(url.path)")
            }
        } else {
            video = url
            folder = url.deletingLastPathComponent()
        }
    }

    /// Selected fields of the app's capture.json, when it is there. Read
    /// loosely so the bench does not depend on the iOS-only capture package.
    var sidecar: [String: Any]? {
        let url = folder.appendingPathComponent("capture.json")
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

func line(_ label: String, _ value: String) {
    print(label.padding(toLength: 26, withPad: " ", startingAt: 0) + value)
}

func format(_ value: Double?, _ pattern: String) -> String {
    value.map { String(format: pattern, $0) } ?? "-"
}

// MARK: - Commands

/// What the file itself says: size, frame count, and the frame rate and gaps
/// measured from the timestamps of the decoded frames.
func info(_ clip: Clip) async throws {
    let reader = ClipReader(url: clip.video)
    let details = try await reader.info()
    var times: [Double] = []
    try await reader.forEachFrame { _, time in
        times.append(time.seconds)
    }
    let timeline = FrameTimeline(timestamps: times)
    line("File", clip.video.path)
    line("Size", "\(details.width) x \(details.height)")
    line("Frames", "\(timeline.frameCount)")
    line("Duration", String(format: "%.3f s", timeline.duration))
    line("Frame rate (measured)", String(format: "%.2f fps", timeline.frameRate))
    line("Frame rate (file header)", String(format: "%.2f fps", details.nominalFrameRate))
    line("Longest gap", String(format: "%.2f ms", timeline.longestGap * 1000))
    line("Missing frames", "\(timeline.droppedFrames)")

    guard let sidecar = clip.sidecar else {
        line("capture.json", "not found beside the clip")
        return
    }
    print("")
    print("From capture.json")
    for key in [
        "deviceModel", "systemVersion", "profile", "nominalFrameRate", "achievedFrameRate",
        "sensorDroppedFrames", "writerDroppedFrames", "repeatedFrames", "fieldOfViewDegrees",
        "isoAtStart", "shutterSecondsAtStart", "lowLight", "rollDegrees", "pitchDegrees",
        "phoneMoved", "cameraDistanceMetres", "note"
    ] {
        if let value = sidecar[key] {
            line("  " + key, "\(value)")
        }
    }
    // The recorder's own timestamps against the file's: any disagreement
    // means the file did not keep the timing it was given.
    if let recorded = sidecar["timestamps"] as? [Double], recorded.count == times.count, recorded.count > 1 {
        let recordedStart = recorded[0]
        let fileStart = times[0]
        let worst = zip(recorded, times)
            .map { abs(($0 - recordedStart) - ($1 - fileStart)) }
            .max() ?? 0
        line("  timestamps vs file", String(format: "worst difference %.3f ms", worst * 1000))
    } else if let recorded = sidecar["timestamps"] as? [Double] {
        line("  timestamps vs file", "\(recorded.count) recorded, \(times.count) in the file")
    }
}

/// One frame as a PNG, in the pixel coordinates the analysis uses.
func still(_ clip: Clip, arguments: Arguments) async throws {
    let seconds = try arguments.double("at") ?? 0
    let output = URL(fileURLWithPath: arguments.options["out"] ?? clip.folder.appendingPathComponent("still.png").path)
    let image = try await ClipReader(url: clip.video).image(at: seconds)
    guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw BenchError(description: "Cannot write \(output.path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw BenchError(description: "Cannot write \(output.path)")
    }
    line("Wrote", output.path)
    line("Size", "\(image.width) x \(image.height)")
}

// MARK: - Pose models

/// The pose model a command asked for: `--model vision` (the default) or
/// `--model yolo`.
func estimator(named name: String, arguments: Arguments) throws -> any PoseEstimator {
    switch name.lowercased() {
    case "vision", "apple", "applevision":
        return VisionPoseEstimator()
    case "yolo":
        return YOLOModelFile.estimator(at: try yoloModelFile(arguments))
    default:
        throw BenchError(description: "--model is vision or yolo, not \(name)")
    }
}

/// The YOLO model file: `--yolo <file>`, or else the one built into the app,
/// found in App/Resources by walking up from the current folder.
func yoloModelFile(_ arguments: Arguments) throws -> URL {
    if let path = arguments.options["yolo"] {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw BenchError(description: "No YOLO model at \(url.path)")
        }
        return url
    }
    var folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    for _ in 0..<6 {
        if let found = YOLOModelFile.find(in: folder.appendingPathComponent("App/Resources")) {
            return found
        }
        folder.deleteLastPathComponent()
    }
    throw BenchError(description: "No YOLO model. Pass --yolo <yolo…-pose.mlpackage>, or put one in App/Resources. See Tools/yolo/export.sh.")
}

/// One pose model's pass over a clip.
struct PoseRun {
    let track: PoseTrack
    /// Pose time per frame, with the model already loaded.
    let secondsPerFrame: Double?

    var hips: [Keypoint] {
        track.frames.compactMap { $0.hipCentre }
    }

    var meanHipConfidence: Double {
        hips.isEmpty ? 0 : hips.map { $0.confidence }.reduce(0, +) / Double(hips.count)
    }

    func framesSeeing(_ name: KeypointName) -> Int {
        track.frames.filter { ($0.keypoints[name]?.confidence ?? 0) >= 0.3 }.count
    }
}

/// Runs a pose model over the clip. With a calibration the athlete is looked
/// for and followed exactly as the app does it; without one the whole frame
/// is searched and the frame is taken to be 24 m wide.
func runPose(_ clip: Clip, estimator: any PoseEstimator, calibration: LaneCalibration? = nil) async throws -> PoseRun {
    // Loading a model file is not part of the time per frame.
    if let yolo = estimator as? YOLOPoseEstimator {
        try await yolo.prepare()
    }
    let pipeline = TimingPipeline(estimator: estimator)
    let started = Date()
    let track: PoseTrack
    if let calibration {
        track = try await pipeline.track(
            clip: clip.video,
            pixelsPerMetre: { calibration.pixelsPerMetre(atPixelX: $0) },
            startZone: { AthleteRegion.startZone(calibration: calibration, imageWidth: $0, imageHeight: $1) }
        )
    } else {
        track = try await pipeline.track(clip: clip.video)
    }
    let elapsed = Date().timeIntervalSince(started)
    return PoseRun(track: track, secondsPerFrame: track.frames.isEmpty ? nil : elapsed / Double(track.frames.count))
}

/// The markers beside a clip, fitted. Nil when there are none.
func calibration(for clip: Clip, arguments: Arguments) throws -> LaneCalibration? {
    let saved = clip.folder.appendingPathComponent("calibration.json")
    if arguments.options["marks"] == nil, arguments.options["lane"] == nil,
       FileManager.default.fileExists(atPath: saved.path) {
        return try JSONDecoder().decode(LaneCalibration.self, from: Data(contentsOf: saved))
    }
    let marksPath = arguments.options["marks"] ?? clip.folder.appendingPathComponent("marks.json").path
    guard let marksData = try? Data(contentsOf: URL(fileURLWithPath: marksPath)) else {
        return nil
    }
    let marks = try JSONDecoder().decode([CalibrationMark].self, from: marksData)
    let laneWidth = try arguments.double("lane") ?? CalibrationLayout.trackLaneWidth
    return try LaneCalibration.fit(marks: marks, laneWidth: laneWidth)
}

/// Runs the pose model over the clip and saves the track.
func pose(_ clip: Clip, arguments: Arguments) async throws -> PoseTrack {
    let estimator = try estimator(named: arguments.options["model"] ?? "vision", arguments: arguments)
    let run = try await runPose(clip, estimator: estimator)
    let track = run.track

    let output = URL(fileURLWithPath: arguments.options["out"] ?? clip.folder.appendingPathComponent("pose.json").path)
    try JSONEncoder().encode(track).write(to: output, options: .atomic)

    line("Pose model", estimator.id)
    line("Frames", "\(track.frames.count)")
    line("Frames with a hip", "\(run.hips.count)")
    line("Mean hip confidence", String(format: "%.2f", run.meanHipConfidence))
    for name in [KeypointName.leftKnee, .rightKnee, .leftAnkle, .rightAnkle] {
        line("Frames with \(name.rawValue)", "\(run.framesSeeing(name))")
    }
    line("Time per frame", format(run.secondsPerFrame.map { $0 * 1000 }, "%.1f ms on this Mac"))
    line("Wrote", output.path)
    return track
}

/// Both pose models on the same clip, side by side: what each found, how long
/// each took, the times each gives, and how far apart they put the hip.
func compare(_ clip: Clip, arguments: Arguments) async throws {
    let calibration = try calibration(for: clip, arguments: arguments)
    let estimators = [
        try estimator(named: "vision", arguments: arguments),
        try estimator(named: "yolo", arguments: arguments)
    ]
    var runs: [PoseRun] = []
    for estimator in estimators {
        FileHandle.standardError.write(Data("Running \(estimator.id)…\n".utf8))
        let run = try await runPose(clip, estimator: estimator, calibration: calibration)
        let output = clip.folder.appendingPathComponent("pose-\(estimator.id).json")
        try JSONEncoder().encode(run.track).write(to: output, options: .atomic)
        runs.append(run)
    }

    func row(_ label: String, _ values: [String]) {
        print(label.padding(toLength: 26, withPad: " ", startingAt: 0)
            + values.map { $0.padding(toLength: 18, withPad: " ", startingAt: 0) }.joined())
    }
    row("", estimators.map { $0.id })
    row("Frames", runs.map { "\($0.track.frames.count)" })
    row("Frames with a hip", runs.map { "\($0.hips.count)" })
    row("Mean hip confidence", runs.map { String(format: "%.2f", $0.meanHipConfidence) })
    for name in [KeypointName.leftKnee, .rightKnee, .leftAnkle, .rightAnkle] {
        row("Frames with \(name.rawValue)", runs.map { "\($0.framesSeeing(name))" })
    }
    row("Time per frame", runs.map { format($0.secondsPerFrame.map { $0 * 1000 }, "%.1f ms") })

    // Times, when the markers are there to turn pixels into metres.
    var timings: [TimingResult?] = []
    if let calibration {
        var problems: [String] = []
        for (estimator, run) in zip(estimators, runs) {
            do {
                timings.append(try TimingPipeline.measure(
                    track: run.track,
                    keypoints: estimator.keypoints,
                    calibration: calibration
                ).timing)
            } catch {
                timings.append(nil)
                problems.append("\(estimator.id) could not be timed: \(error)")
            }
        }
        row("Start", timings.map { format($0?.start.time, "%.3f s") })
        row("0 to 5 m", timings.map { format($0?.splits.at5, "%.3f s") })
        row("0 to 10 m", timings.map { format($0?.splits.at10, "%.3f s") })
        row("10 to 20 m", timings.map { format($0?.splits.segment10to20, "%.3f s") })
        row("20 m", timings.map { format($0?.splits.at20, "%.3f s") })
        row("Top speed", timings.map { format($0?.topSpeed?.speed, "%.2f m/s") })
        row("Frames bridged", timings.map { $0.map { "\($0.bridgedFrames)" } ?? "-" })
        row("Outlier frames", timings.map { $0.map { "\($0.outlierFrames)" } ?? "-" })
        for problem in problems {
            print(problem)
        }
    } else {
        print("No markers beside the clip, so no times. Pass --marks, or put marks.json beside the clip.")
    }

    // Where each model puts the hip, on the frames where both found it.
    print("")
    let first = runs[0].track.frames
    let second = runs[1].track.frames
    var acrossFrame: [Double] = []
    var upFrame: [Double] = []
    var along: [Double] = []
    for (a, b) in zip(first, second) where abs(a.time - b.time) < 1e-6 {
        guard let hipA = a.hipCentre, let hipB = b.hipCentre, hipA.confidence >= 0.3, hipB.confidence >= 0.3 else {
            continue
        }
        acrossFrame.append(hipB.position.x - hipA.position.x)
        upFrame.append(hipB.position.y - hipA.position.y)
        if let calibration,
           let metresA = calibration.along(atPixelX: hipA.position.x),
           let metresB = calibration.along(atPixelX: hipB.position.x) {
            along.append(metresB - metresA)
        }
    }
    func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
    func spread(_ values: [Double]) -> Double {
        let centre = mean(values)
        return values.isEmpty ? 0 : (values.map { ($0 - centre) * ($0 - centre) }.reduce(0, +) / Double(values.count)).squareRoot()
    }
    print("Hip position, \(estimators[1].id) minus \(estimators[0].id), on \(acrossFrame.count) frames where both found it")
    if acrossFrame.isEmpty {
        print("  No frames in common.")
    } else {
        line("  Across the frame", String(format: "mean %+.1f px, spread %.1f px, largest %.1f px", mean(acrossFrame), spread(acrossFrame), acrossFrame.map { abs($0) }.max() ?? 0))
        line("  Up and down", String(format: "mean %+.1f px, spread %.1f px, largest %.1f px", mean(upFrame), spread(upFrame), upFrame.map { abs($0) }.max() ?? 0))
        if !along.isEmpty {
            line("  Along the lane", String(format: "mean %+.1f cm, spread %.1f cm, largest %.1f cm", mean(along) * 100, spread(along) * 100, (along.map { abs($0) }.max() ?? 0) * 100))
        }
    }
    if timings.count == 2, let a = timings[0]?.splits.at20, let b = timings[1]?.splits.at20 {
        line("20 m time difference", String(format: "%+.3f s", b - a))
    }
    print("")
    print("Inspect offset and spread. A spatial offset can change the instant the hip crosses a fixed station.")
    for estimator in estimators {
        line("Wrote", clip.folder.appendingPathComponent("pose-\(estimator.id).json").path)
    }
}

/// Start, splits and top speed, from a saved pose track when there is one.
func time(_ clip: Clip, arguments: Arguments) async throws {
    guard let calibration = try calibration(for: clip, arguments: arguments) else {
        throw BenchError(description: "Provide calibration.json, marks.json or --marks.")
    }
    let check = CalibrationCheck(calibration)

    let posePath = arguments.options["pose"] ?? clip.folder.appendingPathComponent("pose.json").path
    let track: PoseTrack
    if let data = try? Data(contentsOf: URL(fileURLWithPath: posePath)) {
        track = try JSONDecoder().decode(PoseTrack.self, from: data)
        line("Pose track", "\(posePath) (\(track.estimatorID))")
    } else {
        print("No saved pose track; running the pose model.")
        let model = try estimator(named: arguments.options["model"] ?? "vision", arguments: arguments)
        track = try await runPose(clip, estimator: model, calibration: calibration).track
        print("")
    }

    let facts = clip.sidecar ?? [:]
    var flags: Set<RunFlag> = []
    if ["sensorDroppedFrames", "writerDroppedFrames", "timelineDroppedFrames"].contains(where: { (facts[$0] as? Int ?? 0) > 0 }) {
        flags.insert(.framesDropped)
    }
    if let rate = facts["achievedFrameRate"] as? Double, rate < 119 { flags.insert(.belowMinimumFrameRate) }
    if facts["lowLight"] as? Bool == true { flags.insert(.lowLight) }
    let output = try TimingPipeline.measure(
        track: track,
        keypoints: Set(track.frames.flatMap { $0.keypoints.keys }),
        calibration: calibration, phoneMoved: facts["phoneMoved"] as? Bool ?? false,
        repeatedFrames: facts["repeatedFrames"] as? Int ?? 0, captureFlags: flags
    )
    let timing = output.timing
    line("Calibration", "\(calibration.kind.rawValue), largest marker error \(String(format: "%.1f cm", check.maxResidual * 100))")
    line("Image scale", String(format: "%.0f px per metre", output.quality.pixelsPerMetre))
    line("Frame rate", String(format: "%.1f fps", timing.frameRate))
    line("Start", String(format: "%.3f s into the clip", timing.start.time))
    line("First movement (fit)", format(timing.start.extrapolatedOnsetTime.map { timing.start.time - $0 }, "%.3f s before the start frame"))
    line("0 to 5 m", format(timing.splits.at5, "%.3f s"))
    line("0 to 10 m", format(timing.splits.at10, "%.3f s"))
    line("10 to 20 m", format(timing.splits.segment10to20, "%.3f s"))
    line("20 m", format(timing.splits.at20, "%.3f s"))
    line("Top speed", format(timing.topSpeed?.speed, "%.2f m/s"))
    line("Missing hip frames", "\(timing.bridgedFrames)")
    line("Outlier frames", "\(timing.outlierFrames)")
    for flag in timing.flags.sorted(by: { $0.rawValue < $1.rawValue }) {
        line("Flag", flag.message)
    }
}

let usage = """
sprintbench: run the app's analysis on a clip, on the Mac.

  sprintbench info  <clip>                         frame rate, gaps and capture record
  sprintbench still <clip> [--at seconds] [--out file.png]
  sprintbench pose  <clip> [--model vision|yolo] [--out pose.json]
                                                   run a pose model, save the track
  sprintbench time  <clip> [--marks marks.json] [--pose pose.json] [--lane metres]
  sprintbench angles <pose.json>                   projected knee and elbow flexion CSV\n  sprintbench compare <clip> [--marks marks.json]  Apple Vision and YOLO on the same clip

<clip> is a video file, or a clip folder holding video.mov.
YOLO needs a model file: --yolo <yolo…-pose.mlpackage>, or one in App/Resources.
"""

do {
    let raw = Array(CommandLine.arguments.dropFirst())
    guard let command = raw.first, raw.count >= 2 else {
        print(usage)
        exit(raw.isEmpty ? 0 : 64)
    }
    let arguments = try Arguments(Array(raw.dropFirst()))
    guard let path = arguments.positional.first else {
        throw BenchError(description: "Which clip?")
    }
    if command == "angles" {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let track = try JSONDecoder().decode(PoseTrack.self, from: data)
        print(ProjectedAngles.csv(track), terminator: "")
        exit(0)
    }
    let clip = try Clip(path: path)
    switch command {
    case "info":
        try await info(clip)
    case "still":
        try await still(clip, arguments: arguments)
    case "pose":
        _ = try await pose(clip, arguments: arguments)
    case "time":
        try await time(clip, arguments: arguments)
    case "compare":
        try await compare(clip, arguments: arguments)
    default:
        print(usage)
        exit(64)
    }
} catch {
    FileHandle.standardError.write(Data("sprintbench: \(error)\n".utf8))
    exit(1)
}
