import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import SprintCore

/// Everything the analysis needs to know about a finished recording.
public struct RecordedClip: Sendable {
    public let url: URL
    public let profile: CaptureProfile
    public let width: Int
    public let height: Int
    /// Presentation timestamp of every written frame, in seconds.
    public let timestamps: [Double]
    /// How much each frame differs from the one before it.
    public let frameDifferences: [Double]
    /// Frames the camera dropped before they reached the app.
    public let sensorDroppedFrames: Int
    /// Frames the file writer could not take in time.
    public let writerDroppedFrames: Int
    /// True when the picture was more than one stop under-exposed at the
    /// start of the recording with the short shutter in place.
    public let lowLight: Bool
    /// Frames per second the camera was asked for.
    public let nominalFrameRate: Double
    /// Horizontal field of view of the format used, in degrees.
    public let fieldOfViewDegrees: Double
    /// ISO and shutter when the picture was locked, at the start of the recording.
    public let isoAtStart: Double
    public let shutterSecondsAtStart: Double

    public var timeline: FrameTimeline {
        FrameTimeline(timestamps: timestamps)
    }

    public var repeatedFrames: Int {
        RepeatedFrames.count(differences: frameDifferences)
    }

    /// Flags this recording raises on its own, before any analysis.
    public var flags: Set<RunFlag> {
        var flags: Set<RunFlag> = []
        let timeline = self.timeline
        if timeline.droppedFrames > 0 || sensorDroppedFrames > 0 || writerDroppedFrames > 0 {
            flags.insert(.framesDropped)
        }
        if repeatedFrames > 0 {
            flags.insert(.framesRepeated)
        }
        if timeline.frameRate < 119 {
            flags.insert(.belowMinimumFrameRate)
        }
        if lowLight {
            flags.insert(.lowLight)
        }
        return flags
    }
}

/// A point-in-time view of the camera, for the capture screens to poll.
public struct CaptureSnapshot: Sendable {
    public var isRecording = false
    public var framesRecorded = 0
    public var sensorDroppedFrames = 0
    /// Exposure error in stops. Below −1 means the picture is too dark for
    /// the short shutter.
    public var exposureOffset: Double = 0
}

/// Owns the capture session: one back wide camera, one video data output,
/// stabilisation off, frames written with their own timestamps.
///
/// Not yet run on a device. Session work happens on `sessionQueue` and frame
/// work on `videoQueue`; nothing here touches the main thread.
public final class CameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    public let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "sprint.capture.session")
    private let videoQueue = DispatchQueue(label: "sprint.capture.video", qos: .userInitiated)
    private let output = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var isConfigured = false

    // Touched on videoQueue only.
    private var recorder: ClipRecorder?
    private var recordingURL: URL?
    private var sensorDropped = 0
    private var lowLightAtStart = false

    private var activeProfile: CaptureProfile = .minimum
    private var activeWidth = 0
    private var activeHeight = 0
    private var activeFrameRate = 0.0
    private var activeFieldOfView = 0.0
    private var isoAtStart = 0.0
    private var shutterAtStart = 0.0

    // Touched on videoQueue only.
    private var frameTap: (@Sendable (CVPixelBuffer, CMTime) -> Void)?
    private var tapInterval = 1
    private var tapCounter = 0
    private var stillRequests: [Int: CheckedContinuation<CGImage?, Never>] = [:]
    private var nextStillRequest = 0
    private let imageContext = CIContext()

    public static func backWideCamera() -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    public static func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    /// Size of the recorded frames in pixels, once configured.
    public var videoSize: CGSize {
        CGSize(width: activeWidth, height: activeHeight)
    }

    public var profile: CaptureProfile {
        activeProfile
    }

    public var captureDevice: AVCaptureDevice? {
        device
    }

    /// Horizontal field of view of the format in use, in degrees. Zero until
    /// the camera is configured.
    public var fieldOfViewDegrees: Double {
        activeFieldOfView
    }

    /// Frames per second the camera is locked to.
    public var frameRate: Double {
        activeFrameRate
    }

    // MARK: - Setup

    /// Sets the session up for a profile. Call before `start()`. Safe to call
    /// again to change profile.
    public func configure(profile: CaptureProfile) throws {
        var thrown: Error?
        sessionQueue.sync {
            do {
                try self.configureOnQueue(profile: profile)
            } catch {
                thrown = error
            }
        }
        if let thrown {
            throw thrown
        }
    }

    private func configureOnQueue(profile: CaptureProfile) throws {
        guard let device = Self.backWideCamera() else {
            throw CaptureError.noCamera
        }
        // Asking again for the profile already in use changes nothing, so the
        // picture does not glitch when one capture screen follows another.
        if isConfigured, profile == activeProfile, activeWidth > 0 {
            return
        }
        guard let format = Self.bestFormat(on: device, for: profile) else {
            throw CaptureError.profileNotSupported(profile)
        }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        if !isConfigured {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                throw CaptureError.cannotAddInput
            }
            session.addInput(input)

            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ]
            // Never throw frames away to keep up: a dropped frame is recorded
            // as a drop, not hidden.
            output.alwaysDiscardsLateVideoFrames = false
            output.setSampleBufferDelegate(self, queue: videoQueue)
            guard session.canAddOutput(output) else {
                throw CaptureError.cannotAddOutput
            }
            session.addOutput(output)
            self.device = device
            isConfigured = true
        }

        let description = format.cameraFormat
        let rate = profile == .minimum ? min(description.maxFrameRate, 60) : profile.frameRate
        let frameDuration = CMTime(value: 1, timescale: CMTimeScale(rate.rounded()))

        try device.lockForConfiguration()
        device.activeFormat = format
        // Lock the frame rate so the camera cannot slow down in poor light.
        device.activeVideoMinFrameDuration = frameDuration
        device.activeVideoMaxFrameDuration = frameDuration
        device.unlockForConfiguration()

        if let connection = output.connection(with: .video), connection.isVideoStabilizationSupported {
            // Stabilisation warps the frame and breaks calibration.
            connection.preferredVideoStabilizationMode = .off
        }

        activeProfile = profile
        activeWidth = description.width
        activeHeight = description.height
        activeFrameRate = rate
        activeFieldOfView = Double(format.videoFieldOfView)
    }

    /// The format for a profile: exact size, enough frame rate, standard
    /// 8-bit video range preferred.
    static func bestFormat(on device: AVCaptureDevice, for profile: CaptureProfile) -> AVCaptureDevice.Format? {
        let candidates = device.formats.filter { format in
            let description = format.cameraFormat
            guard description.width == profile.width, description.height == profile.height else {
                return false
            }
            if profile == .minimum {
                return true
            }
            return description.maxFrameRate >= profile.frameRate - 0.5
        }
        let standard = candidates.filter { $0.isStandardVideoRange }
        let pool = standard.isEmpty ? candidates : standard
        if profile == .minimum {
            return pool.max { $0.cameraFormat.maxFrameRate < $1.cameraFormat.maxFrameRate }
        }
        // Among formats that reach the rate, take the one that does not
        // overshoot it, which is usually the unbinned one. Where several tie,
        // take the widest view, so the choice is the same every time and the
        // tripod can stand closer. Whether the wider or the narrower view
        // measures better is a Phase 0 question.
        return pool.min { first, second in
            let a = first.cameraFormat.maxFrameRate
            let b = second.cameraFormat.maxFrameRate
            if a != b {
                return a < b
            }
            return first.videoFieldOfView > second.videoFieldOfView
        }
    }

    public func start() {
        sessionQueue.async {
            if self.isConfigured, !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    public func stop() {
        sessionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    // MARK: - Picture

    /// Caps the shutter at `shutter` seconds to limit motion blur, and leaves
    /// ISO on automatic so the exposure can still adapt.
    public func useShortShutter(_ shutter: Double = 1.0 / 1000.0) throws {
        guard let device else {
            throw CaptureError.notConfigured
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        // Keep the cap inside what this format can do, or the camera throws.
        let shortest = CMTimeGetSeconds(device.activeFormat.minExposureDuration)
        let longest = CMTimeGetSeconds(device.activeFormat.maxExposureDuration)
        let capped = min(max(shutter, shortest), longest)
        device.activeMaxExposureDuration = CMTime(seconds: capped, preferredTimescale: 1_000_000)
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
    }

    /// Locks focus, exposure and white balance so nothing shifts during the
    /// run. Call once the athlete is set.
    public func lockPicture() throws {
        guard let device else {
            throw CaptureError.notConfigured
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.isFocusModeSupported(.locked) {
            device.focusMode = .locked
        }
        if device.isExposureModeSupported(.locked) {
            device.exposureMode = .locked
        }
        if device.isWhiteBalanceModeSupported(.locked) {
            device.whiteBalanceMode = .locked
        }
    }

    // MARK: - Recording

    public func startRecording(to url: URL) throws {
        guard isConfigured, activeWidth > 0 else {
            throw CaptureError.notConfigured
        }
        let newRecorder = try ClipRecorder(
            url: url,
            width: activeWidth,
            height: activeHeight,
            frameRate: activeFrameRate
        )
        let underExposed = Double(device?.exposureTargetOffset ?? 0) < -1
        isoAtStart = Double(device?.iso ?? 0)
        shutterAtStart = device.map { CMTimeGetSeconds($0.exposureDuration) } ?? 0
        videoQueue.sync {
            self.sensorDropped = 0
            self.lowLightAtStart = underExposed
            self.recordingURL = url
            self.recorder = newRecorder
        }
    }

    public func stopRecording() async throws -> RecordedClip {
        let state: (recorder: ClipRecorder?, url: URL?, dropped: Int, lowLight: Bool) = videoQueue.sync {
            let current = (self.recorder, self.recordingURL, self.sensorDropped, self.lowLightAtStart)
            self.recorder = nil
            self.recordingURL = nil
            return current
        }
        guard let recorder = state.recorder, let url = state.url else {
            throw CaptureError.notRecording
        }
        guard await recorder.finish() else {
            throw CaptureError.recordingFailed
        }
        return RecordedClip(
            url: url,
            profile: activeProfile,
            width: activeWidth,
            height: activeHeight,
            timestamps: recorder.timestamps,
            frameDifferences: recorder.differences,
            sensorDroppedFrames: state.dropped,
            writerDroppedFrames: recorder.writerDroppedFrames,
            lowLight: state.lowLight,
            nominalFrameRate: activeFrameRate,
            fieldOfViewDegrees: activeFieldOfView,
            isoAtStart: isoAtStart,
            shutterSecondsAtStart: shutterAtStart
        )
    }

    // MARK: - Stills

    /// The next frame from the camera as an image, at full recorded
    /// resolution. Calibration markers are tapped on this, not on the small
    /// live preview, so a tap can be placed to the pixel. Nil if no frame
    /// arrives within a second and a half.
    public func captureStill() async -> CGImage? {
        await withCheckedContinuation { continuation in
            videoQueue.async {
                let id = self.nextStillRequest
                self.nextStillRequest += 1
                self.stillRequests[id] = continuation
                self.videoQueue.asyncAfter(deadline: .now() + 1.5) {
                    self.stillRequests.removeValue(forKey: id)?.resume(returning: nil)
                }
            }
        }
    }

    private func fulfilStillRequests(with sampleBuffer: CMSampleBuffer) {
        guard !stillRequests.isEmpty else {
            return
        }
        var image: CGImage?
        if let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let source = CIImage(cvPixelBuffer: buffer)
            image = imageContext.createCGImage(source, from: source.extent)
        }
        let waiting = stillRequests
        stillRequests = [:]
        for continuation in waiting.values {
            continuation.resume(returning: image)
        }
    }

    /// Stops recording and deletes the file: the athlete never ran.
    public func discardRecording() {
        let state: (recorder: ClipRecorder?, url: URL?) = videoQueue.sync {
            let current = (self.recorder, self.recordingURL)
            self.recorder = nil
            self.recordingURL = nil
            return current
        }
        state.recorder?.cancel()
        if let url = state.url {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Live look

    /// Hands every `interval`th frame to `tap`, on the video queue, for the
    /// live monitor that finds the athlete. Pass nil to stop. The tap must
    /// return at once and must not keep the buffer for long: the camera has
    /// only a few to hand out.
    public func setFrameTap(every interval: Int = 16, _ tap: (@Sendable (CVPixelBuffer, CMTime) -> Void)?) {
        videoQueue.async {
            self.frameTap = tap
            self.tapInterval = max(1, interval)
            self.tapCounter = 0
        }
    }

    public func snapshot() -> CaptureSnapshot {
        let offset = Double(device?.exposureTargetOffset ?? 0)
        return videoQueue.sync {
            CaptureSnapshot(
                isRecording: self.recorder != nil,
                framesRecorded: self.recorder?.timestamps.count ?? 0,
                sensorDroppedFrames: self.sensorDropped,
                exposureOffset: offset
            )
        }
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        recorder?.append(sampleBuffer)
        fulfilStillRequests(with: sampleBuffer)
        if let frameTap {
            tapCounter += 1
            if tapCounter >= tapInterval, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
                tapCounter = 0
                frameTap(buffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            }
        }
    }

    public func captureOutput(
        _ output: AVCaptureOutput,
        didDrop sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if recorder != nil {
            sensorDropped += 1
        }
    }
}
