import Foundation

/// Settings for the timing stage. Defaults follow the build plan; the values
/// marked draft are to be tuned on Phase 0 clips.
public struct TimingConfiguration: Sendable, Hashable {
    /// Hip points below this pose confidence are bridged, not trusted.
    public var minimumConfidence: Double = 0.3
    /// Zero-lag low-pass cutoff for hip position, in hertz. Draft.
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
    /// Frames where the hip was bridged because the pose model was unsure.
    public let bridgedFrames: Int
    /// Frames replaced by the outlier filter.
    public let outlierFrames: Int
    public let flags: Set<RunFlag>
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
            flags: flags.union(extra)
        )
    }
}

public enum TimingError: Error, Equatable, Sendable {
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
        let observations = track.frames.compactMap { frame -> HipObservation? in
            guard let hip = frame.hipCentre else {
                return nil
            }
            return HipObservation(time: frame.time, pixel: hip.position, confidence: hip.confidence)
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

        // 1. Pixels to metres. Frames the pose model was unsure about are
        //    left empty and bridged from their neighbours.
        let raw: [Double?] = observations.map { observation -> Double? in
            guard observation.confidence >= configuration.minimumConfidence else {
                return nil
            }
            return calibration.along(atPixelX: observation.pixel.x, across: across)
        }
        let bridged = raw.filter { $0 == nil }.count
        guard let filled = bridge(raw, times: times) else {
            throw TimingError.noUsableHip
        }

        // 2. Clean: outliers out, then a zero-lag low-pass.
        let hampel = HampelFilter.apply(
            filled,
            halfWindow: configuration.hampelHalfWindow,
            sigmas: configuration.hampelSigmas
        )
        let timeline = FrameTimeline(timestamps: times)
        let smooth = LowPassFilter.zeroLag(
            hampel.values,
            sampleRate: timeline.frameRate,
            cutoff: configuration.cutoff
        )
        let samples = zip(times, smooth).map { HipSample(time: $0, along: $1) }

        // 3. Start, splits, top speed.
        guard let start = configuration.start.detect(in: samples) else {
            throw TimingError.startNotFound
        }
        let running = Array(samples[start.index...])
        let splits = SplitTimer.splits(in: running, startTime: start.time)
        let topSpeed = Kinematics.topSpeed(in: running, window: configuration.topSpeedWindow)

        // 4. Plausibility checks. A failed check flags the run; it never
        //    silently changes a number.
        var flags: Set<RunFlag> = []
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
            bridgedFrames: bridged,
            outlierFrames: hampel.replaced.count,
            flags: flags
        )
    }

    /// Fills empty samples by straight-line interpolation in time. Leading
    /// and trailing gaps take the nearest known value. Returns nil when there
    /// is nothing to interpolate from.
    static func bridge(_ values: [Double?], times: [Double]) -> [Double]? {
        let known = values.indices.filter { values[$0] != nil }
        guard known.count >= 2, let firstKnown = known.first, let lastKnown = known.last else {
            return nil
        }
        var out = [Double](repeating: 0, count: values.count)
        var previous = firstKnown
        var nextPosition = 0
        for index in values.indices {
            if let value = values[index] {
                out[index] = value
                previous = index
                continue
            }
            if index < firstKnown {
                out[index] = values[firstKnown] ?? 0
                continue
            }
            if index > lastKnown {
                out[index] = values[lastKnown] ?? 0
                continue
            }
            while nextPosition < known.count, known[nextPosition] < index {
                nextPosition += 1
            }
            let next = known[nextPosition]
            let a = values[previous] ?? 0
            let b = values[next] ?? 0
            let span = times[next] - times[previous]
            let fraction = span > 0 ? (times[index] - times[previous]) / span : 0
            out[index] = a + fraction * (b - a)
        }
        return out
    }
}
