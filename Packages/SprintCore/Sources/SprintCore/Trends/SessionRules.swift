import Foundation

// What a run means for the rest of the session.
//
// Charlie Francis stopped speed work on two signals, and both are things a
// timed run can show:
//
// - A personal best or a near-best. "If the athlete performs a personal best
//   on the third repetition of a prescribed five ... the last two
//   repetitions are not performed. We move on to the next training element."
// - The first drop in quality. "When the quality of the runs deteriorates
//   speed work must stop."
//
// He also spent most of his time holding athletes back, so the app reports
// the signal and the rule and leaves the decision with the coach. It never
// asks for another run.

public enum SessionAdvice: Sendable, Hashable {
    /// How a drop from today's best was judged.
    public enum DropReason: Sendable, Hashable {
        /// Slower than today's best by more than the measured timing noise.
        case beyondNoise
        /// Timing noise is not measured yet, so only a run under 95% of
        /// today's best counts: by then it is no longer a sprint.
        case belowSprint
    }

    /// Faster than the best on record.
    /// - margin: seconds faster.
    /// - noiseMeasured: false until the app's timing noise is known, when a
    ///   small margin cannot be told from noise.
    case newBest(margin: Double, best: Double, noiseMeasured: Bool)
    /// Level with the best on record: the same time as shown, or within the
    /// measured timing noise of it.
    case levelWithBest(best: Double)
    /// Slower than the best earlier run of this session.
    case droppedOff(behind: Double, todaysBest: Double, reason: DropReason)

    public var headline: String {
        switch self {
        case .newBest(let margin, _, _):
            return "New best by \(Self.seconds(margin))"
        case .levelWithBest:
            return "Level with the best"
        case .droppedOff(let behind, _, _):
            return "\(Self.seconds(behind)) off today's best"
        }
    }

    public var detail: String {
        switch self {
        case .newBest(_, let best, let noiseMeasured):
            var text = "Faster than the best like-for-like run of the last twelve weeks, \(Self.seconds(best)). Charlie Francis's rule: after a best, stop this part of the session and move on. Do not go for another."
            if !noiseMeasured {
                text += " The app's timing noise is not measured yet, so a small margin may not be a real gain. His rule covers a near-best as well."
            }
            return text
        case .levelWithBest(let best):
            return "As good as the best like-for-like run of the last twelve weeks, \(Self.seconds(best)). Charlie Francis stopped speed work on a best or a near-best: move on to the next part of the session."
        case .droppedOff(_, let todaysBest, let reason):
            let how: String
            switch reason {
            case .beyondNoise:
                how = "Slower than today's best, \(Self.seconds(todaysBest)), by more than timing noise."
            case .belowSprint:
                how = "Under \(Intensity.sprintFloor)% of today's best, \(Self.seconds(todaysBest))."
            }
            return how + " If this run was meant flat out, quality has started to drop. Charlie Francis's rule: stop speed work for the day at the first drop."
        }
    }

    private static func seconds(_ value: Double) -> String {
        String(format: "%.2f s", value)
    }
}

public enum SessionRules {
    /// How far back "this session" looks. Draft: four hours covers a long
    /// warm-up and full recoveries, and keeps a morning session apart from
    /// an evening one.
    public static let sessionWindow: TimeInterval = 4 * 3600

    /// Reads a just-finished run against the athlete's history.
    ///
    /// - Parameters:
    ///   - time: the run's time over the test distance, in seconds.
    ///   - date: when the run was made. Only earlier runs are looked at.
    ///   - history: the athlete's other runs over the same distance.
    ///   - conditions: how this run was made. Only like-for-like runs are
    ///     looked at.
    ///   - smallestRealChange: the smallest time difference that is more
    ///     than measurement noise, in seconds. Nil until it is measured.
    /// - Returns: nil when the run is neither a best nor a drop, which is
    ///   most runs.
    public static func advise(
        time: Double,
        on date: Date,
        history: [TimedRun],
        conditions: RunConditions = RunConditions(),
        smallestRealChange: Double?,
        sessionWindow: TimeInterval = sessionWindow
    ) -> SessionAdvice? {
        guard time > 0 else {
            return nil
        }
        let sessionStart = date.addingTimeInterval(-sessionWindow)

        // A best only means something against a best set before today. An
        // athlete with nothing on record before this session beats their
        // own warm-up runs, not a best.
        if Intensity.recentBest(before: sessionStart, in: history, for: conditions) != nil,
           let best = Intensity.recentBest(before: date, in: history, for: conditions) {
            let shownTime = hundredths(time)
            let shownBest = hundredths(best)
            if shownTime < shownBest {
                let margin = best - time
                if let noise = smallestRealChange, margin < noise {
                    return .levelWithBest(best: best)
                }
                return .newBest(margin: margin, best: best, noiseMeasured: smallestRealChange != nil)
            }
            if shownTime == shownBest {
                return .levelWithBest(best: best)
            }
            if let noise = smallestRealChange, time - best <= noise {
                return .levelWithBest(best: best)
            }
        }

        // A drop is judged against the best earlier run of this session.
        let today = Intensity.eligible(history, for: conditions)
            .filter { $0.date < date && $0.date >= sessionStart }
        guard let todaysBest = today.map({ $0.time }).min(), time > todaysBest else {
            return nil
        }
        let behind = time - todaysBest
        if let noise = smallestRealChange {
            return behind > noise
                ? .droppedOff(behind: behind, todaysBest: todaysBest, reason: .beyondNoise)
                : nil
        }
        let percent = Int((100 * todaysBest / time).rounded())
        return percent < Intensity.sprintFloor
            ? .droppedOff(behind: behind, todaysBest: todaysBest, reason: .belowSprint)
            : nil
    }

    /// A time as the report shows it, in whole hundredths of a second.
    private static func hundredths(_ time: Double) -> Int {
        Int((time * 100).rounded())
    }
}

extension MeasuredAccuracy {
    /// The accuracy figures in force. Everything is unmeasured until the
    /// Phase 6 validation replaces this.
    public static let current = notYetMeasured

    /// The smallest real change for a metric, by the name used on the
    /// accuracy page. Nil while it is unmeasured.
    public func smallestRealChange(of metric: String) -> Double? {
        entries.first { $0.metric == metric }?.smallestRealChange
    }
}
