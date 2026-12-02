import AnalysisKit
import AVFoundation
import CaptureKit
import CoreGraphics
import Foundation
import Observation
import PoseKit
import SprintCore

/// State for one test session, from choosing a profile to the result.
///
/// The camera path has been compiled but not yet run on a phone. The demo
/// path (no camera, as in the Simulator) runs the same calibration and timing
/// code on the synthetic scene.
@MainActor
@Observable
final class CaptureModel {
    enum Stage: Equatable {
        case setup
        case calibrate
        case run
        case processing
        case result
    }

    /// One marker the coach is asked to tap.
    struct Target: Equatable {
        let line: LaneLine
        let distance: Double

        var prompt: String {
            let row = line == .near ? "near" : "far"
            return "Tap the base of the \(row)-line marker at \(Int(distance)) m"
        }

        var shortLabel: String {
            "\(line == .near ? "N" : "F")\(Int(distance))"
        }
    }

    let camera = CameraController()
    let stillness = StillnessMonitor()
    let capabilities = DeviceCapabilities.probe()

    var stage: Stage = .setup
    var profile: CaptureProfile = .minimum
    var athlete: Athlete?
    var laneWidth = CalibrationLayout.trackLaneWidth
    var cameraAllowed = true

    /// The frame the markers are tapped on, at full recorded resolution.
    var calibrationStill: CGImage?
    var isTakingStill = false
    var marks: [CalibrationMark] = []
    var calibration: LaneCalibration?
    var calibrationCheck: CalibrationCheck?

    var isRecording = false
    var progress = 0.0
    var clip: RecordedClip?
    var output: PipelineOutput?
    var folderName: String?
    var errorMessage: String?

    private var cameraIsOpen = false
    private var attitudeAtStart: StillnessMonitor.State?

    init() {
        profile = capabilities.defaultProfile
    }

    /// True where there is no camera, as in the Simulator. The flow then runs
    /// on the synthetic scene so every screen can still be used.
    var isDemo: Bool {
        !capabilities.hasCamera
    }

    // MARK: - Camera

    func openCamera() async {
        guard !isDemo, !cameraIsOpen else {
            return
        }
        cameraAllowed = await CameraController.requestAccess()
        guard cameraAllowed else {
            return
        }
        do {
            try camera.configure(profile: profile)
            try camera.useShortShutter()
            camera.start()
            stillness.start()
            cameraIsOpen = true
        } catch {
            errorMessage = "The camera could not be set up for \(profile.summary)."
        }
    }

    func closeCamera() {
        guard cameraIsOpen else {
            return
        }
        camera.stop()
        stillness.stop()
        cameraIsOpen = false
    }

    /// How far back the tripod has to stand for the lens in use to hold the
    /// 20 m plus run-off. Nil until the camera is configured.
    var distanceNeeded: Double? {
        if isDemo {
            return DemoScene.scene.cameraDistance
        }
        return Framing.distanceNeeded(horizontalFieldOfViewDegrees: camera.fieldOfViewDegrees)
    }

    // MARK: - Calibration

    /// Near row first, then the far row.
    var targets: [Target] {
        CalibrationLayout.nearDistances.map { Target(line: .near, distance: $0) }
            + CalibrationLayout.farDistances.map { Target(line: .far, distance: $0) }
    }

    var nextTarget: Target? {
        marks.count < targets.count ? targets[marks.count] : nil
    }

    /// True once the near row is complete, when the coach may stop and use a
    /// single-line calibration instead of tapping the far row.
    var canUseNearRowOnly: Bool {
        marks.count == CalibrationLayout.nearDistances.count
    }

    /// Freezes one frame for the markers to be tapped on. Any earlier taps
    /// belong to the old picture, so they are cleared.
    func takeStill() async {
        guard !isTakingStill else {
            return
        }
        isTakingStill = true
        defer { isTakingStill = false }
        clearMarks()
        if isDemo {
            calibrationStill = DemoScene.still()
            return
        }
        await openCamera()
        // The first frames after the camera starts are still settling
        // exposure and focus.
        try? await Task.sleep(for: .milliseconds(600))
        var image = await camera.captureStill()
        if image == nil {
            image = await camera.captureStill()
        }
        calibrationStill = image
        if image == nil, errorMessage == nil {
            errorMessage = "No picture arrived from the camera. Try again."
        }
    }

    func addMark(atPixel pixel: CGPoint) {
        guard let target = nextTarget else {
            return
        }
        // Carrying on to the far row after a near-row-only fit: that fit no
        // longer describes the markers, so it goes until the row is complete.
        calibration = nil
        calibrationCheck = nil
        marks.append(CalibrationMark(
            line: target.line,
            distance: target.distance,
            pixel: Point2D(x: Double(pixel.x), y: Double(pixel.y))
        ))
        errorMessage = nil
        if nextTarget == nil {
            fitCalibration()
        }
    }

    /// Moves the last marker by whole pixels, for the final touch after a tap.
    func nudgeLastMark(dx: Double, dy: Double) {
        guard var last = marks.popLast() else {
            return
        }
        last.pixel = Point2D(x: last.pixel.x + dx, y: last.pixel.y + dy)
        marks.append(last)
        if calibration != nil {
            fitCalibration()
        }
    }

    func undoMark() {
        guard !marks.isEmpty else {
            return
        }
        marks.removeLast()
        calibration = nil
        calibrationCheck = nil
    }

    func clearMarks() {
        marks = []
        calibration = nil
        calibrationCheck = nil
    }

    func fitCalibration() {
        do {
            let fitted = try LaneCalibration.fit(marks: marks, laneWidth: laneWidth)
            calibration = fitted
            calibrationCheck = CalibrationCheck(fitted)
            errorMessage = nil
        } catch {
            calibration = nil
            calibrationCheck = nil
            errorMessage = "Those markers do not make a usable calibration. Check the order and tap them again."
        }
    }

    /// Accepts the calibration and starts watching for a bumped tripod.
    func acceptCalibration() {
        guard calibration != nil else {
            return
        }
        stillness.markCalibrated()
        stage = .run
    }

    /// True when the same calibration can be used for another run: there is
    /// one, and the phone has not moved since it was accepted.
    var canReuseCalibration: Bool {
        calibration != nil && !stillness.state.movedSinceCalibration
    }

    // MARK: - Recording

    func startRecording() {
        do {
            let name = UUID().uuidString
            let folder = try RunFiles.folder(named: name)
            try camera.lockPicture()
            try camera.startRecording(to: RunFiles.video(in: folder))
            attitudeAtStart = stillness.state
            folderName = name
            isRecording = true
            errorMessage = nil
        } catch {
            errorMessage = "Recording could not start."
        }
    }

    func stopAndAnalyse() async {
        guard isRecording, let calibration else {
            return
        }
        isRecording = false
        stage = .processing
        progress = 0
        let motion = stillness.state
        let phoneMoved = motion.movedSinceCalibration
        do {
            let recorded = try await camera.stopRecording()
            clip = recorded
            // Let exposure and focus adapt again before the next run.
            try? camera.useShortShutter()
            let folder = folderName.flatMap { try? RunFiles.folder(named: $0) }
            if let folder {
                // The recording's own facts go beside the video straight
                // away, so the clip is usable even if analysis fails.
                let sidecar = CaptureSidecar(
                    clip: recorded,
                    rollDegrees: motion.isAvailable ? attitudeAtStart?.rollDegrees : nil,
                    pitchDegrees: motion.isAvailable ? attitudeAtStart?.pitchDegrees : nil,
                    phoneMoved: motion.isAvailable ? phoneMoved : nil
                )
                try? sidecar.write(toFolder: folder)
                if let data = try? JSONEncoder().encode(marks) {
                    try? data.write(to: RunFiles.marks(in: folder))
                }
            }
            let pipeline = TimingPipeline(estimator: VisionPoseEstimator())
            let result = try await pipeline.run(
                clip: recorded.url,
                calibration: calibration,
                phoneMoved: phoneMoved,
                repeatedFrames: recorded.repeatedFrames,
                captureFlags: recorded.flags,
                progress: { [weak self] value in
                    Task { @MainActor in
                        self?.progress = value
                    }
                }
            )
            if let folder, let data = try? JSONEncoder().encode(result.track) {
                // Keep the pose track beside the video so the run can be
                // measured again without running the pose model.
                try? data.write(to: RunFiles.pose(in: folder))
            }
            output = result
            stage = .result
        } catch let error as TimingError {
            fail(Self.message(for: error))
        } catch {
            fail("This run could not be analysed.")
        }
    }

    /// The demo run: the model sprint on the synthetic scene, measured with
    /// the calibration the coach just tapped. Only offered without a camera.
    func runDemo() async {
        guard isDemo, let calibration else {
            return
        }
        stage = .processing
        progress = 0
        for step in 1...10 {
            try? await Task.sleep(for: .milliseconds(60))
            progress = Double(step) / 10
        }
        do {
            output = try TimingPipeline.measure(
                track: DemoScene.scene.poseTrack(estimatorID: "synthetic-demo"),
                keypoints: [.midHip],
                calibration: calibration
            )
            stage = .result
        } catch let error as TimingError {
            fail(Self.message(for: error))
        } catch {
            fail("The demo run could not be analysed.")
        }
    }

    private static func message(for error: TimingError) -> String {
        switch error {
        case .startNotFound:
            return "No start was found. The athlete needs to be still at the start mark for about a second before running."
        case .noUsableHip:
            return "The athlete could not be tracked in this clip."
        case .tooFewFrames:
            return "The clip is too short to analyse."
        }
    }

    private func fail(_ message: String) {
        errorMessage = message
        stage = .run
    }

    /// Back to the run screen for another attempt in the same session.
    func runAgain() {
        output = nil
        clip = nil
        folderName = nil
        errorMessage = nil
        stage = canReuseCalibration ? .run : .calibrate
        if stage == .calibrate {
            clearMarks()
            calibrationStill = nil
        }
    }

    /// Ends the session and returns to the setup form.
    func finish() {
        closeCamera()
        output = nil
        clip = nil
        folderName = nil
        errorMessage = nil
        calibrationStill = nil
        clearMarks()
        stage = .setup
    }

    // MARK: - Saving

    /// Builds the stored record for the finished run.
    func makeRun() -> Run? {
        guard let output else {
            return nil
        }
        let run = Run(
            frameRate: output.timing.frameRate,
            width: output.track.imageWidth,
            height: output.track.imageHeight
        )
        run.athlete = athlete
        run.flagsRaw = output.timing.flags.map { $0.rawValue }.sorted()
        run.startTime = output.timing.start.time
        run.split5 = output.timing.splits.at5
        run.split10 = output.timing.splits.at10
        run.split20 = output.timing.splits.at20
        run.topSpeed = output.timing.topSpeed?.speed
        run.analysisVersion = output.analysisVersion
        run.poseModelID = output.track.estimatorID
        run.folderName = folderName
        return run
    }
}
