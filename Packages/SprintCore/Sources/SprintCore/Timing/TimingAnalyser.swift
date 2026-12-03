import Foundation

/// Settings for the timing stage. Defaults follow the build plan; the values
/// marked draft are to be tuned on Phase 0 clips.
public struct TimingConfiguration: Sendable, Hashable {
    /// Hip points below this pose confidence are bridged, not trusted.
    public var minimumConfidence: Double = 0.3
    /// Maximum supported interval between trusted hip observations, in seconds. Pilot threshold.
    public var maximumObservationGap: Double = 0.040
    /// Zero-lag low-pass cutoff for hip position, in hertz.
    public var cutoff: Double = 15
    public var hampelHalfWindow: Int = 3
    public var hampelSigmas: Double = 3
    /// Rolling window for top speed, in seconds. Set by the brief.
    public var topSpeedWindow: Double = 0.1
    /// Faster than any human sprint: a speed above this flags the run.
    public var maximumPlausibleSpeed: Double = 13
    /// Acceleration above this flags the run. Draft. The plan first said
    /// 7 m/s², but an ordinary sprint start reaches 8 to 10 m/s², so that
    /// limit would flag good runs.
    public var maximumPlausibleAcceleration: Double = 12
    /// Allowed gap between the 10 to 20 m split speed and the speed curve
    /// over the same stretch, as a fraction. Draft.
    public var speedConsistencyTolerance: Double = 0.03
    public var start = StartDetector()

    public init() {}
}

public struct TimingResult: Sendable, Hashable, Codable {
    public let start: StartResult
    public let splits: SplitTimes
    public let topSpeed: TopSpeed?
    /// Cleaned hip positions, on the clip's clock.
    public let samples: [HipSample]
    /// Frames per second measured from the timestamps.
    public let frameRate: Double
    /// Frames without a trusted hip. Older analyses counted interpolated frames.
    public let bridgedFrames: Int
    /// Frames replaced by the outlier filter.
    public let outlierFrames: Int
    public let flags: Set<RunFlag>
    /// Absent on recordings produced before evidence-aware timing.
    public var crossings: [CrossingEvidence]?
    public var courseSpeeds: [TopSpeed]?
    public var longestObservationGap: Double?

}

extension TimingResult {
    /// The same result with extra flags, for example ones the capture layer
    /// raised before analysis.
    public func adding(flags extra: Set<RunFlag>) -> TimingResult {
        TimingResult(
            start: start,
            splits: splits,
            topSpeed: topSpeed,
            samples: samples,
            frameRate: frameRate,
            bridgedFrames: bridgedFrames,
            outlierFrames: outlierFrames,
            flags: flags.union(extra), crossings: crossings, courseSpeeds: courseSpeeds, longestObservationGap: longestObservationGap
        )
    }
}

public enum TimingError: Error, Equatable, Sendable {
    case invalidTimeline
    case tooFewFrames
    case noUsableHip
    case startNotFound
}

/// Phase 1 of the analysis: hip track in, start, splits and top speed out.
public enum TimingAnalyser {
    /// One observation of the hip in the frame.
    public struct HipObservation: Sendable, Hashable {
        public var time: Double
        public var pixel: Point2D
        public var confidence: Double

        public init(time: Double, pixel: Point2D, confidence: Double) {
            self.time = time
            self.pixel = pixel
            self.confidence = confidence
        }
    }

    public static func analyse(
        track: PoseTrack,
        calibration: LaneCalibration,
        across: Double? = nil,
        configuration: TimingConfiguration = TimingConfiguration()
    ) throws -> TimingResult {
        let observations = track.frames.map { frame in
            let hip = frame.hipCentre
            return HipObservation(time: frame.time, pixel: hip?.position ?? Point2D(x: 0, y: 0), confidence: hip?.confidence ?? -.infinity)
        }
        return try analyse(
            hip: observations,
            calibration: calibration,
            across: across,
            configuration: configuration
        )
    }

    public static func analyse(
        hip observations: [HipObservation],
        calibration: LaneCalibration,
        across: Double? = nil,
        configuration: TimingConfiguration = TimingConfiguration()
    ) throws -> TimingResult {
        guard observations.count >= 12 else {
            throw TimingError.tooFewFrames
        }
        let times = observations.map { $0.time }

        guard times.allSatisfy(\.isFinite), zip(times, times.dropFirst()).allSatisfy({ $0 < $1 }) else {
            throw TimingError.invalidTimeline
        }
        let timeline = FrameTimeline(timestamps: times)
        guard timeline.frameInterval > 0, timeline.frameInterval.isFinite else { throw TimingError.invalidTimeline }
        let raw = observations.map { observation -> Double? in
            guard observation.confidence >= configuration.minimumConfidence, observation.pixel.x.isFinite,
                  let value = calibration.along(atPixelX: observation.pixel.x, across: across), value.isFinite else { return nil }
            return value
        }
        let observed = ObservedTrack(raw, times: times, interval: timeline.frameInterval, config: configuration)
        guard let initial = observed.sections.first, initial.count >= 3 else { throw TimingError.noUsableHip }
        let initialSamples = initial.map(\.sample)
        guard let start = configuration.start.detect(in: initialSamples),
              start.time - initialSamples[0].time >= configuration.start.setWindow else { throw TimingError.startNotFound }
        let samples = observed.sections.flatMap { $0.map(\.sample) }
        let events = [0.0, 5, 10, 20].map { observed.crossing($0, from: start.time) }
        func duration(to distance: Double) -> Double? {
            events.first { $0.distance == distance }?.time.map { $0 - start.time }
        }
        let splits = SplitTimes(at5: duration(to: 5), at10: duration(to: 10), at20: duration(to: 20))
        var flags: Set<RunFlag> = []
        let lastInCourse = events.last?.time ?? samples.last!.time
        if (events.last?.time == nil && times.last! - samples.last!.time > configuration.maximumObservationGap)
            || observed.sections.dropFirst().contains(where: { ($0.first?.sample.time ?? .infinity) <= lastInCourse })
            || events.contains(where: { $0.status == .trackingGap }) {
            flags.insert(.trackingGap)
        }
        var running = initialSamples.filter { $0.time >= start.time && $0.time < lastInCourse }
        let complete = events.last?.time != nil && initialSamples.last!.time >= lastInCourse
        if complete { running.append(HipSample(time: lastInCourse, along: 20)) }
        let speeds = complete ? Kinematics.rollingSpeeds(in: running, window: configuration.topSpeedWindow) : []
        let topSpeed = speeds.max { $0.speed < $1.speed }

        if let top = topSpeed, top.speed > configuration.maximumPlausibleSpeed {
            flags.insert(.implausibleSpeed)
        }
        if let peak = Kinematics.peakAcceleration(in: running, window: configuration.topSpeedWindow),
           peak > configuration.maximumPlausibleAcceleration {
            flags.insert(.implausibleAcceleration)
        }
        if let splitSpeed = splits.speed10to20, let at10 = splits.at10, let at20 = splits.at20 {
            let from = start.time + at10
            let to = start.time + at20
            let inSplit = Kinematics.windowedSpeeds(in: running, window: configuration.topSpeedWindow)
                .filter { $0.time >= from && $0.time <= to }
                .map { $0.speed }
            if let curveSpeed = Statistics.mean(inSplit), splitSpeed > 0,
               abs(curveSpeed - splitSpeed) / splitSpeed > configuration.speedConsistencyTolerance {
                flags.insert(.speedCurveMismatch)
            }
        }
        if timeline.droppedFrames > 0 {
            flags.insert(.framesDropped)
        }
        if timeline.frameRate < 119 {
            flags.insert(.belowMinimumFrameRate)
        }
        if calibration.kind == .singleLine {
            flags.insert(.singleLineCalibration)
        }

        return TimingResult(
            start: start,
            splits: splits,
            topSpeed: topSpeed,
            samples: samples,
            frameRate: timeline.frameRate,
            bridgedFrames: observed.missing,
            outlierFrames: observed.outliers,
            flags: flags, crossings: events, courseSpeeds: speeds, longestObservationGap: observed.longestGap
        )
    }

}
