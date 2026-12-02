import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import PoseKit
import SprintCore

/// Version of the analysis as a whole. Stored with every run so a result from
/// one version is never silently compared with a later one.
public enum AnalysisVersion {
    public static let current = "0.1.0-phase1"
}

public struct PipelineOutput: Sendable {
    public let track: PoseTrack
    public let timing: TimingResult
    public let quality: RunQuality
    public let analysisVersion: String

    public init(track: PoseTrack, timing: TimingResult, quality: RunQuality, analysisVersion: String) {
        self.track = track
        self.timing = timing
        self.quality = quality
        self.analysisVersion = analysisVersion
    }
}

/// Phase 1 pipeline: clip in, start, splits and top speed out.
///
/// Decode, follow the athlete, estimate pose, then hand the hip track to the
/// measurement core. Step events, joint angles and scoring join this pipeline
/// in later phases.
///
/// Not yet run on a device.
public struct TimingPipeline: Sendable {
    public let estimator: any PoseEstimator
    public var configuration = TimingConfiguration()
    /// How far around the hip the pose model looks, in metres each way.
    public var cropHalfSize = 1.4
    /// Below this hip confidence the athlete counts as lost and the model
    /// looks at the whole frame again.
    public var lostConfidence = 0.2

    public init(estimator: any PoseEstimator) {
        self.estimator = estimator
    }

    public func run(
        clip url: URL,
        calibration: LaneCalibration,
        phoneMoved: Bool = false,
        repeatedFrames: Int = 0,
        captureFlags: Set<RunFlag> = [],
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> PipelineOutput {
        let reader = ClipReader(url: url)
        let info = try await reader.info()
        let fullFrame = CGRect(x: 0, y: 0, width: info.width, height: info.height)

        var frames: [PoseFrame] = []
        var firstTime: Double?
        var region = fullFrame
        var previousHip: Keypoint?

        try await reader.forEachFrame { buffer, time in
            let frame = try await estimator.estimate(in: buffer, region: region, at: time)
            frames.append(frame)
            if firstTime == nil {
                firstTime = frame.time
            }

            // Follow the athlete: the next crop is centred where the hip is
            // heading, so the model always sees the athlete at full resolution.
            if let hip = frame.hipCentre, hip.confidence >= lostConfidence {
                var centreX = hip.position.x
                if let last = previousHip {
                    centreX += hip.position.x - last.position.x
                }
                let scale = calibration.pixelsPerMetre(atPixelX: hip.position.x) ?? Double(info.width) / 24
                let half = cropHalfSize * scale
                region = CGRect(
                    x: centreX - half,
                    y: hip.position.y - half,
                    width: 2 * half,
                    height: 2 * half
                ).intersection(fullFrame)
                if region.isNull || region.isEmpty {
                    region = fullFrame
                }
                previousHip = hip
            } else {
                region = fullFrame
                previousHip = nil
            }

            if let progress, let firstTime, info.duration > 0 {
                progress(min(1, max(0, (frame.time - firstTime) / info.duration)))
            }
        }

        let track = PoseTrack(
            estimatorID: estimator.id,
            imageWidth: info.width,
            imageHeight: info.height,
            frames: frames
        )
        return try Self.measure(
            track: track,
            keypoints: estimator.keypoints,
            calibration: calibration,
            phoneMoved: phoneMoved,
            repeatedFrames: repeatedFrames,
            captureFlags: captureFlags,
            configuration: configuration
        )
    }

    /// Everything after the pose model: a saved pose track in, the result out.
    ///
    /// The pose track is the raw record of a run. Keeping this step separate
    /// means a run can be measured again in milliseconds when a threshold, a
    /// filter or the calibration changes, without running the pose model.
    public static func measure(
        track: PoseTrack,
        keypoints: Set<KeypointName>,
        calibration: LaneCalibration,
        phoneMoved: Bool = false,
        repeatedFrames: Int = 0,
        captureFlags: Set<RunFlag> = [],
        configuration: TimingConfiguration = TimingConfiguration()
    ) throws -> PipelineOutput {
        var timing = try TimingAnalyser.analyse(
            track: track,
            calibration: calibration,
            configuration: configuration
        )

        // Image scale at the middle of the run, for the metric gates.
        let midPixel = calibration.pixelX(atMetres: 10) ?? Double(track.imageWidth) / 2
        let quality = RunQuality(
            frameRate: timing.frameRate,
            pixelsPerMetre: calibration.pixelsPerMetre(atPixelX: midPixel) ?? 0,
            droppedFrames: FrameTimeline(timestamps: track.frames.map { $0.time }).droppedFrames,
            repeatedFrames: repeatedFrames,
            keypoints: keypoints,
            calibration: calibration.kind,
            phoneMoved: phoneMoved
        )
        // Flags from the recording itself and from the run quality travel
        // with the result.
        timing = timing.adding(flags: quality.flags.union(captureFlags))

        return PipelineOutput(
            track: track,
            timing: timing,
            quality: quality,
            analysisVersion: AnalysisVersion.current
        )
    }
}
