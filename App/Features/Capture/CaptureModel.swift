import AnalysisKit
import AVFoundation
import CaptureKit
import CoreGraphics
import Foundation
import Observation
import PoseKit
import SprintCore
import UIKit

/// What is kept beside a run so its report can be shown again later without
/// re-analysing the clip.
struct StoredResult: Codable {
    var timing: TimingResult
    var quality: RunQuality
    var analysisVersion: String
    /// The athlete's height as read from the video, if they stood tall
    /// before the run. Missing from results stored before this was added.
    var standingHeight: StandingHeightEstimate?
}

/// State for one test session, from choosing a profile to the result.
///
/// The camera path has been compiled but not yet run on a phone. The demo
/// path (no camera, as in the Simulator) runs the same calibration, Ready
/// detection and timing code on the synthetic scene.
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
    /// How this test's runs are started, on what and in what. Chosen on the
    /// setup form and copied onto every run saved from it. The surface
    /// starts as the track, to match the lane above.
    var conditions = RunConditions(surface: .track)
    /// The one cue given to the athlete. Kept from run to run until changed.
    var cue = ""
    /// How the run just made felt, and the coach's note on it.
    var feel: RunFeel?
    var runNote = ""
    var cameraAllowed = true

    /// The frame the markers are tapped on, at full recorded resolution.
    var calibrationStill: CGImage?
    var isTakingStill = false
    var marks: [CalibrationMark] = []
    var calibration: LaneCalibration?
    var calibrationCheck: CalibrationCheck?
    /// When the calibration in use was accepted.
    var calibratedAt: Date?
    /// The stored record of this tripod position, shared by its runs.
    var session: TestSession?

    /// When on, the app starts and stops the recording itself by watching
    /// the athlete. The Record button always works as well.
    var isAutomatic = true
    var monitor = RunMonitor()
    /// Where the live look last saw the athlete's hip, in frame pixels.
    var liveHip: Point2D?

    var isRecording = false
    var progress = 0.0
    var clip: RecordedClip?
    var output: PipelineOutput?
    var folderName: String?
    var trial: FieldTrial?
    private var frozenPNG: Data?
    private var frozenGeometry: CalibrationGeometry?
    private var interrupted = false
    private var captureChoice = PoseModelChoice.current
    var isSaved = false
    var errorMessage: String?
    /// Something worth telling the coach that is not an error.
    var notice: String?

    private var cameraIsOpen = false
    private var attitudeAtStart: StillnessMonitor.State?
    private var liveMonitor: LiveAthleteMonitor?
    private var startedByHand = false
    private var demoTask: Task<Void, Never>?
    /// What the live look saw of the athlete before the recording began.
    /// The clip opens with the athlete already set, so this is where they
    /// are most likely to have stood tall.
    private var liveFrames: [PoseFrame] = []
    /// The best height reading from live frames already dropped.
    private var liveHeight: StandingHeightEstimate?
    /// About a minute of live looks.
    private static let liveFrameLimit = 900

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

    /// Stops the camera. The motion sensors keep running while there is a
    /// calibration that could be used again, so a bumped tripod is noticed
    /// even with the camera off.
    func closeCamera() {
        stopWatching()
        guard cameraIsOpen else {
            return
        }
        camera.stop()
        if calibration == nil {
            stillness.stop()
        }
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

    /// Width of the frames being recorded, in pixels.
    var imageWidth: Int {
        calibrationStill?.width ?? Int(camera.videoSize.width)
    }

    var imageHeight: Int {
        calibrationStill?.height ?? Int(camera.videoSize.height)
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

    /// Whether the calibrated lane sits well in the frame.
    var framing: FramingCheck? {
        guard let calibration, imageWidth > 0 else {
            return nil
        }
        return FramingCheck(calibration: calibration, imageWidth: imageWidth)
    }

    /// The 0, 5, 10, 15 and 20 m lines as they lie in the frame, for drawing
    /// over the picture. Seeing them land on the markers is the quickest
    /// check that the calibration is right.
    var splitLines: [(from: Point2D, to: Point2D)] {
        guard let calibration else {
            return []
        }
        return CalibrationLayout.nearDistances.compactMap { calibration.splitLine(atMetres: $0) }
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
            frozenGeometry = geometry
            frozenPNG = calibrationStill.flatMap { UIImage(cgImage: $0).pngData() }
            return
        }
        let wasOpen = cameraIsOpen
        await openCamera()
        if !wasOpen {
            // The first frames after the camera starts are still settling
            // exposure and focus.
            try? await Task.sleep(for: .milliseconds(600))
        }
        stillness.markCalibrated()
        frozenGeometry = geometry
        var image = await camera.captureStill()
        if image == nil {
            image = await camera.captureStill()
        }
        frozenPNG = image.flatMap { UIImage(cgImage: $0).pngData() }
        calibrationStill = image
        if image == nil, errorMessage == nil {
            errorMessage = "No picture arrived from the camera. Try again."
        }
    }

    /// Back to the live picture to aim again. The taps belonged to the old
    /// picture, so they go with it.
    func retakeStill() {
        clearMarks()
        calibrationStill = nil
        errorMessage = nil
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
        frozenPNG = nil
        frozenGeometry = nil
        marks = []
        calibration = nil
        calibrationCheck = nil
        calibratedAt = nil
        session = nil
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

    /// Accepts the calibration, starts watching for a bumped tripod, and
    /// makes the record of this tripod position that its runs will share.
    func acceptCalibration() {
        guard let calibration, canAcceptCalibration else {
            errorMessage = "Check the marker fit and level the tripod. Retake the picture if the camera has moved."
            return
        }
        calibratedAt = Date()
        let record = TestSession(
            profile: isDemo ? .minimum : profile,
            deviceModel: DeviceInfo.modelIdentifier
        )
        record.marksData = try? JSONEncoder().encode(marks)
        record.calibrationData = try? JSONEncoder().encode(calibration)
        record.calibrationKindRaw = calibration.kind.rawValue
        record.calibrationResidual = calibrationCheck?.maxResidual
        session = record
        stage = .run
    }

    /// True when the same calibration can be used for another run: there is
    /// one, and the phone has not moved since it was accepted.
    var canReuseCalibration: Bool {
        session != nil && canAcceptCalibration
    }

    private var geometry: CalibrationGeometry {
        CalibrationGeometry(profile: profile, laneWidth: laneWidth, cameraID: camera.captureDevice?.uniqueID ?? "demo",
            width: isDemo ? imageWidth : Int(camera.videoSize.width), height: isDemo ? imageHeight : Int(camera.videoSize.height),
            fieldOfView: camera.fieldOfViewDegrees, zoom: Double(camera.captureDevice?.videoZoomFactor ?? 1))
    }

    var canAcceptCalibration: Bool {
        let motion = stillness.state
        return calibrationStill != nil && calibrationCheck?.verdict == .good && frozenGeometry == geometry &&
            (isDemo || (motion.isAvailable && motion.isLevel && !motion.movedSinceCalibration))
    }

    /// Straight to the run screen with the calibration already in hand.
    func beginWithLastCalibration() {
        guard canReuseCalibration else {
            return
        }
        prepareForRun()
        stage = .run
    }

    /// The app cannot watch the motion sensors while it is in the
    /// background, so a calibration does not survive a trip there.
    func invalidateCalibration() {
        frozenGeometry = nil
        if isRecording {
            interrupted = true
            return
        }
        if stage == .result || stage == .processing { return }
        stopWatching()
        clearMarks()
        calibrationStill = nil
        if stage == .run { stage = .calibrate }
        if stage == .setup { stillness.stop() }
    }

    // MARK: - Watching the athlete

    /// Starts the live look that drives Ready and auto-stop. A few frames a
    /// second go to the pose model; the recording itself is untouched.
    func startWatching() {
        guard !isDemo, cameraIsOpen, let calibration, liveMonitor == nil else {
            return
        }
        monitor.reset()
        liveHip = nil
        // The live look uses the pose model chosen in Settings. It only
        // decides when to record, so if that model cannot be made it falls
        // back to Apple Vision; the analysis itself never falls back.
        let estimator = (try? PoseModelChoice.current.makeEstimator()) ?? VisionPoseEstimator()
        let live = LiveAthleteMonitor(estimator: estimator, calibration: calibration)
        liveMonitor = live
        // About fifteen looks a second, whatever the recording frame rate.
        let interval = max(1, Int((camera.frameRate / 15).rounded()))
        camera.setFrameTap(every: interval) { [weak self] buffer, time in
            live.offer(buffer, at: time) { [weak self] sample in
                Task { @MainActor [weak self] in
                    self?.handle(sample)
                }
            }
        }
    }

    func stopWatching() {
        guard liveMonitor != nil else {
            return
        }
        camera.setFrameTap(nil)
        liveMonitor = nil
        liveHip = nil
    }

    private func handle(_ sample: LiveSample) {
        guard stage == .run, liveMonitor != nil else {
            return
        }
        liveHip = sample.hip
        if !isRecording, let pose = sample.pose {
            keepForHeight(pose)
        }
        guard isAutomatic, !startedByHand else {
            return
        }
        apply(monitor.update(time: sample.time, along: sample.along))
    }

    /// Keeps a live look for reading the athlete's height later. When the
    /// wait is long, the older half is read now and dropped.
    private func keepForHeight(_ pose: PoseFrame) {
        liveFrames.append(pose)
        guard liveFrames.count > Self.liveFrameLimit else {
            return
        }
        liveHeight = heightFromLiveLook()
        liveFrames.removeFirst(Self.liveFrameLimit / 2)
    }

    /// The athlete's height from the live looks before this run, if they
    /// stood tall and still in any of them.
    private func heightFromLiveLook() -> StandingHeightEstimate? {
        guard let calibration else {
            return liveHeight
        }
        let recent = StandingHeightEstimator().estimate(frames: liveFrames, calibration: calibration)
        return StandingHeightEstimate.longer(liveHeight, recent)
    }

    private func apply(_ action: RunMonitor.Action) {
        switch action {
        case .none:
            break
        case .startRecording:
            notice = nil
            if isDemo {
                isRecording = true
            } else {
                startRecording()
            }
        case .stopRecording(let reason):
            if reason == .timeout {
                notice = "The athlete went out of sight during the run, so the recording was stopped on a timer."
            }
            guard !isDemo else {
                return
            }
            Task {
                await stopAndAnalyse()
            }
        case .discardRecording:
            discardRecording()
            notice = "No run followed Ready, so that recording was thrown away."
        }
    }

    // MARK: - Recording

    /// The Record button. Takes over from the automatic start for this run.
    func recordByHand() {
        startedByHand = true
        startRecording()
    }

    private func startRecording() {
        guard !isRecording else {
            return
        }
        guard canReuseCalibration else {
            errorMessage = "The camera setup has changed. Retake the calibration picture."
            return
        }
        do {
            let folder = try beginAttempt()
            try camera.lockPicture()
            try camera.startRecording(to: RunFiles.video(in: folder))
            attitudeAtStart = stillness.state
            isSaved = false
            isRecording = true
            errorMessage = nil
        } catch {
            fail("Recording could not start. " + error.localizedDescription)
        }
    }

    /// Stops and deletes a recording that no run followed.
    private func discardRecording() {
        isRecording = false
        guard !isDemo else {
            return
        }
        camera.discardRecording()
        endAttempt(.cancelled, reason: "No run followed Ready.")
        releaseAttempt()
        try? camera.useShortShutter()
    }

    func stopAndAnalyse() async {
        guard isRecording, let calibration else {
            return
        }
        isRecording = false
        stopWatching()
        stage = .processing
        progress = 0
        let motion = stillness.state
        let phoneMoved = interrupted || motion.movedSinceCalibration
        do {
            let recorded = try await camera.stopRecording()
            clip = recorded
            // Let exposure and focus adapt again before the next run.
            try? camera.useShortShutter()
            let folder = try attemptFolder()
            do {
                // The recording's own facts go beside the video straight
                // away, so the clip is usable even if analysis fails.
                let sidecar = CaptureSidecar(
                    clip: recorded,
                    rollDegrees: motion.isAvailable ? attitudeAtStart?.rollDegrees : nil,
                    pitchDegrees: motion.isAvailable ? attitudeAtStart?.pitchDegrees : nil,
                    phoneMoved: phoneMoved ? true : (motion.isAvailable ? false : nil)
                )
                try sidecar.write(toFolder: folder)
            }
            let pipeline = TimingPipeline(estimator: try captureChoice.makeEstimator())
            var result = try await pipeline.run(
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
            // The clip rarely shows the athlete upright; the live look
            // before Ready usually does.
            result.standingHeight = StandingHeightEstimate.longer(result.standingHeight, heightFromLiveLook())
            try store(result)
            output = result
            stage = .result
        } catch let error as TimingError {
            fail(Self.message(for: error))
        } catch let error as PoseModelUnavailable {
            fail(error.description)
        } catch let error as YOLOPoseError {
            fail(error.description)
        } catch {
            fail("Analysis or file save failed. " + error.localizedDescription)
        }
    }

    /// Keeps the markers, the pose track and the result beside the video, so
    /// the run can be shown again, re-calibrated or re-measured without
    /// running the pose model.
    private func attemptFolder() throws -> URL {
        guard let folderName else { throw CocoaError(.fileNoSuchFile) }
        return try RunFiles.folder(named: folderName)
    }

    @discardableResult private func beginAttempt() throws -> URL {
        guard let session, let calibration, let frozenGeometry, let frozenPNG else {
            throw CocoaError(.fileNoSuchFile)
        }
        let id = UUID()
        let folder = try RunFiles.folder(named: id.uuidString)
        captureChoice = PoseModelChoice.current
        var entry = FieldTrial(id: id, sessionID: session.uuid, date: Date(), athlete: athlete?.name ?? "Guest",
            conditions: conditions, profile: profile, laneWidth: laneWidth,
            model: isDemo ? "synthetic-demo" : (captureChoice.modelID ?? captureChoice.rawValue),
            analysis: AnalysisVersion.current, demo: isDemo)
        entry.athleteCreatedAt = athlete?.createdAt
        entry.deviceModel = session.deviceModel
        entry.cue = RunContextText.stored(cue)
        try FieldTrialStore.write(entry, name: "trial.json", in: folder)
        trial = entry
        folderName = id.uuidString
        interrupted = false
        try FieldTrialStore.write(marks, name: "marks.json", in: folder)
        try FieldTrialStore.write(calibration, name: "calibration.json", in: folder)
        try FieldTrialStore.write(frozenGeometry, name: "geometry.json", in: folder)
        try frozenPNG.write(to: folder.appendingPathComponent("calibration-still.png"), options: .atomic)
        return folder
    }

    private func store(_ result: PipelineOutput) throws {
        let folder = try attemptFolder()
        guard var entry = trial else { throw CocoaError(.fileNoSuchFile) }
        try FieldTrialStore.write(result.track, name: "pose.json", in: folder)
        let stored = StoredResult(timing: result.timing, quality: result.quality,
            analysisVersion: result.analysisVersion, standingHeight: result.standingHeight)
        try FieldTrialStore.write(stored, name: "result.json", in: folder)
        entry.startPTS = result.timing.start.time
        entry.crossings = result.timing.crossings ?? []
        entry.peakMPS = result.timing.topSpeed?.speed
        entry.flags = result.timing.flags.map(\.rawValue).sorted()
        entry.state = .review
        try FieldTrialStore.write(entry, name: "trial.json", in: folder)
        trial = entry
    }

    func markSaved() throws {
        guard var entry = trial else { throw CocoaError(.fileNoSuchFile) }
        entry.state = .saved
        entry.feel = feel
        entry.coachNote = RunContextText.stored(runNote)
        entry.cue = RunContextText.stored(cue)
        try FieldTrialStore.write(entry, name: "trial.json", in: attemptFolder())
        trial = entry
        isSaved = true
    }

    private func endAttempt(_ state: FieldTrial.State, reason: String) {
        guard var entry = trial else { return }
        entry.state = state
        entry.reason = reason
        do {
            try FieldTrialStore.write(entry, name: "trial.json", in: attemptFolder())
            trial = entry
        } catch { errorMessage = reason + " Could not update the field log. " + error.localizedDescription }
    }

    private func releaseAttempt() {
        folderName = nil
        trial = nil
    }

    // MARK: - Demo

    /// The demo run: a model sprint played in real time through the same
    /// Ready and auto-stop rule the camera feeds, then measured with the
    /// calibration the coach just tapped. Only offered without a camera.
    func runDemo() {
        guard isDemo, calibration != nil, demoTask == nil else {
            return
        }
        monitor.reset()
        notice = nil
        demoTask = Task { [weak self] in
            let scene = DemoScene.liveScene
            var step = 0
            while !Task.isCancelled {
                guard let self, self.stage == .run else {
                    return
                }
                let time = Double(step) / 15
                let along = scene.runPosition(at: time)
                let pixel = scene.project(along: along, across: scene.laneWidth / 2, up: 0.95)
                let inFrame = pixel.x >= 0 && pixel.x <= scene.imageWidth
                self.liveHip = inFrame ? pixel : nil
                let action = self.monitor.update(time: time, along: inFrame ? along : nil)
                self.apply(action)
                if case .stopRecording = action {
                    break
                }
                try? await Task.sleep(for: .milliseconds(66))
                step += 1
            }
            await self?.finishDemo()
        }
    }

    private func finishDemo() async {
        demoTask = nil
        guard isDemo, stage == .run, let calibration else {
            return
        }
        isRecording = false
        liveHip = nil
        stage = .processing
        progress = 0
        for step in 1...8 {
            try? await Task.sleep(for: .milliseconds(60))
            progress = Double(step) / 8
        }
        do {
            try beginAttempt()
            // The drawn athlete stands tall for a second and a half before
            // getting set, so the demo shows a height reading too.
            let result = try TimingPipeline.measure(
                track: DemoScene.liveScene.poseTrack(
                    duration: 6.4,
                    standingHeight: DemoScene.athleteHeight,
                    standingUntil: 1.5,
                    estimatorID: "synthetic-demo"
                ),
                keypoints: [.midHip],
                calibration: calibration
            )
            isSaved = false
            try store(result)
            output = result
            stage = .result
        } catch let error as TimingError {
            fail(Self.message(for: error))
        } catch {
            fail("The demo run could not be analysed.")
        }
    }

    private static func message(for error: TimingError) -> String {
        switch error {
        case .invalidTimeline:
            return "Frame timestamps are invalid. Keep this clip for review and record another attempt."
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
        endAttempt(.rejected, reason: message)
        releaseAttempt()
        prepareForRun()
        stage = .run
    }

    private func prepareForRun() {
        monitor.reset()
        liveMonitor?.reset()
        startedByHand = false
        liveHip = nil
        isRecording = false
        liveFrames = []
        liveHeight = nil
    }

    /// Back to the run screen for another attempt in the same session.
    func runAgain() {
        releaseAttempt()
        feel = nil
        runNote = ""
        output = nil
        clip = nil
        errorMessage = nil
        notice = nil
        prepareForRun()
        stage = canReuseCalibration ? .run : .calibrate
        if stage == .calibrate {
            clearMarks()
            calibrationStill = nil
        }
    }

    /// Ends the session and returns to the setup form. The calibration is
    /// kept while the phone has not moved, so the next test can reuse it.
    func finish() {
        demoTask?.cancel()
        demoTask = nil
        if isRecording, !isDemo {
            camera.discardRecording()
            endAttempt(.cancelled, reason: "Recording closed by coach.")
        }
        releaseAttempt()
        prepareForRun()
        output = nil
        clip = nil
        errorMessage = nil
        notice = nil
        if !canReuseCalibration {
            clearMarks()
            calibrationStill = nil
        }
        closeCamera()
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
        if let trial { run.uuid = trial.id; run.date = trial.date }
        run.athlete = athlete
        run.session = session
        run.flagsRaw = output.timing.flags.map { $0.rawValue }.sorted()
        run.startTime = output.timing.start.time
        run.split5 = output.timing.splits.at5
        run.split10 = output.timing.splits.at10
        run.split20 = output.timing.splits.at20
        run.topSpeed = output.timing.topSpeed?.speed
        run.analysisVersion = output.analysisVersion
        run.poseModelID = output.track.estimatorID
        run.folderName = folderName
        run.conditions = conditions
        run.cue = RunContextText.stored(cue)
        run.feel = feel
        run.note = RunContextText.stored(runNote)
        return run
    }
}
