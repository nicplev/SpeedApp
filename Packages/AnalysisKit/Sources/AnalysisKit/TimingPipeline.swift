import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import PoseKit
import SprintCore

/// Version of the analysis as a whole. Stored with every run so a result from
/// one version is never silently compared with a later one.
public enum AnalysisVersion {
    public static let current = "0.2.0-field-pilot"
}

public struct PipelineOutput: Sendable {
    public let track: PoseTrack
    public let timing: TimingResult
    public let quality: RunQuality
    public let analysisVersion: String
    /// The athlete's height, if they stood tall and still before the run.
    /// The capture screen may replace it with a reading from its live look,
    /// which sees the athlete before the recording starts.
    public var standingHeight: StandingHeightEstimate?

    public init(
        track: PoseTrack,
        timing: TimingResult,
        quality: RunQuality,
        analysisVersion: String,
        standingHeight: StandingHeightEstimate? = nil
    ) {
        self.track = track
        self.timing = timing
        self.quality = quality
        self.analysisVersion = analysisVersion
        self.standingHeight = standingHeight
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
    /// widens the crop around the last accepted hip.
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
        let track = try await self.track(
            clip: url,
            pixelsPerMetre: { calibration.pixelsPerMetre(atPixelX: $0) },
            startZone: { AthleteRegion.startZone(calibration: calibration, imageWidth: $0, imageHeight: $1) },
            progress: progress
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

    /// The pose step on its own: clip in, pose track out. Needs no
    /// calibration, so a plain field clip can be tracked before anyone has
    /// tapped a marker.
    ///
    /// - Parameter pixelsPerMetre: image scale at a pixel x, used to size the
    ///   crop around the athlete. Where it returns nil, the frame is taken to
    ///   be 24 m wide.
    /// - Parameter startZone: where to look until the athlete has been found
    ///   for the first time, given the frame's width and height. Nil means
    ///   the whole frame.
    public func track(
        clip url: URL,
        pixelsPerMetre: (Double) -> Double? = { _ in nil },
        startZone: (Int, Int) -> CGRect? = { _, _ in nil },
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> PoseTrack {
        let reader = ClipReader(url: url)
        let info = try await reader.info()
        let fullFrame = CGRect(x: 0, y: 0, width: info.width, height: info.height)

        var frames: [PoseFrame] = []
        var firstTime: Double?
        // Until the athlete has been seen once, look where they set up. A
        // pose model shown the whole 24 m frame sees a very small athlete.
        let searchRegion = startZone(info.width, info.height) ?? fullFrame
        var lastHip: Keypoint?
        var lastTime: Double?
        var identityLost = false

        try await reader.forEachFrame { buffer, time in
            let seconds = CMTimeGetSeconds(time)
            var region = searchRegion
            var permittedTravel = Double.infinity
            if let hip = lastHip, let lastTime {
                let elapsed = seconds - lastTime
                // Longer absences need manual identification of the athlete.
                if elapsed > 0.4 { identityLost = true }
                let scale = pixelsPerMetre(hip.position.x) ?? Double(info.width) / 24
                let travel = configuration.maximumPlausibleSpeed * max(0, elapsed)
                permittedTravel = (0.30 + travel) * scale
                if let crop = AthleteRegion.around(centreX: hip.position.x, centreY: hip.position.y,
                    halfSize: cropHalfSize + travel, pixelsPerMetre: scale,
                    imageWidth: info.width, imageHeight: info.height) {
                    region = crop
                } else { identityLost = true }
            }
            var frame = PoseFrame(time: seconds, keypoints: [:])
            if !identityLost {
                frame = try await estimator.estimate(in: buffer, region: region, at: time)
                if frame.multiplePeople == true { identityLost = true }
                if let hip = frame.hipCentre, hip.confidence >= max(lostConfidence, configuration.minimumConfidence) {
                    let distance = lastHip.map { hypot(hip.position.x - $0.position.x, hip.position.y - $0.position.y) } ?? 0
                    if distance <= permittedTravel && !identityLost {
                        lastHip = hip
                        lastTime = seconds
                    } else { frame.keypoints = [:] }
                }
            }
            frames.append(frame)
            if firstTime == nil { firstTime = seconds }

            if let progress, let firstTime, info.duration > 0 {
                progress(min(1, max(0, (frame.time - firstTime) / info.duration)))
            }
        }

        return PoseTrack(
            estimatorID: estimator.id,
            imageWidth: info.width,
            imageHeight: info.height,
            frames: frames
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

        // Height, from any stretch before the start where the athlete stood
        // tall. A clip that opens with the athlete already set has none.
        let standingHeight = StandingHeightEstimator().estimate(
            frames: track.frames,
            calibration: calibration,
            before: timing.start.time
        )

        return PipelineOutput(
            track: track,
            timing: timing,
            quality: quality,
            analysisVersion: AnalysisVersion.current,
            standingHeight: standingHeight
        )
    }
}
