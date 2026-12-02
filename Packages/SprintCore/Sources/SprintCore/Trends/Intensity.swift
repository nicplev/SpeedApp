import Foundation

// How hard a run was, as a share of what the athlete can do now.
//
// Two coaching sources draw the same line. Charlie Francis counts speed work
// as 95 to 100% and tempo as 65 to 75%, with nothing useful in between, and
// defines the percentage by time: a 22 s runner over 200 m doing tempo runs
// no faster than 30 s. Stu McMillan calls 75 to 95% of top speed striding
// and anything above it sprinting, and treats the two as different gaits,
// not the same movement done slower.
//
// So a run under 95% is not a slow sprint. It is a different thing, and it
// stays out of baselines and technique trends.

public enum IntensityBand: String, Sendable, Codable, Hashable, CaseIterable {
    /// 95% of the recent best or faster.
    case sprint
    /// 75% up to 95%.
    case stride
    /// Under 75%.
    case tempo

    public var title: String {
        switch self {
        case .sprint: return "Sprint"
        case .stride: return "Stride"
        case .tempo: return "Tempo"
        }
    }

    /// True when a run in this band can be a baseline or count towards a
    /// technique trend.
    public var feedsTrends: Bool {
        self == .sprint
    }
}

/// One earlier run over the same distance, as the intensity rule sees it.
public struct TimedRun: Sendable, Hashable {
    public let date: Date
    /// Seconds over the test distance.
    public let time: Double
    /// False when the run carries a flag that puts its time in doubt. Such a
    /// run cannot set the best that others are measured against.
    public let isTrusted: Bool

    public init(date: Date, time: Double, isTrusted: Bool = true) {
        self.date = date
        self.time = time
        self.isTrusted = isTrusted
    }
}

public struct RunIntensity: Sendable, Hashable {
    /// The best time divided by this run's time, as a percentage. Above 100
    /// when this run is faster than the best it was compared with.
    public let percent: Double
    /// The best earlier time this run was compared with, in seconds.
    public let best: Double

    /// The percentage as shown. The band is read from this number, so the
    /// two can never disagree on screen.
    public var wholePercent: Int {
        Int(percent.rounded())
    }

    public var band: IntensityBand {
        Intensity.band(forPercent: wholePercent)
    }

    /// True when this run beat the best it was compared with.
    public var isNewBest: Bool {
        percent > 100
    }
}

public enum Intensity {
    /// Lowest percentage that counts as a sprint.
    public static let sprintFloor = 95
    /// Lowest percentage that counts as a stride.
    public static let strideFloor = 75
    /// How far back "recent best" looks: twelve weeks, the length of one of
    /// Francis's training periods. Draft: an athlete back from a lay-off is
    /// then measured against what they can do now, not a best from last year.
    public static let recentWindow: TimeInterval = 84 * 24 * 3600

    public static func band(forPercent percent: Int) -> IntensityBand {
        if percent >= sprintFloor {
            return .sprint
        }
        if percent >= strideFloor {
            return .stride
        }
        return .tempo
    }

    /// The fastest trusted run in the window before `date`. Runs on or after
    /// `date` do not count, so a run's rating never changes when the athlete
    /// later improves.
    public static func recentBest(
        before date: Date,
        in runs: [TimedRun],
        window: TimeInterval = recentWindow
    ) -> Double? {
        let earliest = date.addingTimeInterval(-window)
        return runs
            .filter { $0.isTrusted && $0.time > 0 && $0.date < date && $0.date >= earliest }
            .map { $0.time }
            .min()
    }

    /// Rates a run against the athlete's recent best. Nil when there is no
    /// earlier trusted run in the window: a first run has nothing to be a
    /// percentage of.
    public static func rate(
        time: Double,
        on date: Date,
        against runs: [TimedRun],
        window: TimeInterval = recentWindow
    ) -> RunIntensity? {
        guard time > 0, let best = recentBest(before: date, in: runs, window: window) else {
            return nil
        }
        return RunIntensity(percent: 100 * best / time, best: best)
    }
}

extension RunFlag {
    /// True when the flag puts the run's times in doubt, not only its
    /// distances or step metrics. A run with one of these is not rated and
    /// cannot set a best.
    public var affectsTiming: Bool {
        switch self {
        case .uncalibrated, .phoneMoved, .framesDropped, .framesRepeated,
             .implausibleSpeed, .implausibleAcceleration, .speedCurveMismatch:
            return true
        case .singleLineCalibration, .belowMinimumFrameRate, .lowLight:
            return false
        }
    }
}
