import SprintCore
import SwiftUI

/// What the report says about how hard a run was. A guest run has no reading
/// at all, because it has no history to be measured against.
enum IntensityReading: Hashable {
    case rated(RunIntensity)
    /// No earlier trusted run in the last twelve weeks.
    case noRecentBest
    /// The run carries a flag that puts its time in doubt.
    case flagged

    /// Nil unless the run was rated.
    var band: IntensityBand? {
        if case .rated(let intensity) = self {
            return intensity.band
        }
        return nil
    }

    /// False only when the run is known to be slower than a sprint. A first
    /// run cannot be rated and still has to be usable as a baseline.
    var canBeBaseline: Bool {
        switch self {
        case .rated(let intensity): return intensity.band.feedsTrends
        case .noRecentBest: return true
        case .flagged: return false
        }
    }

    /// Short form for a list row and the report's value column.
    var summary: String {
        switch self {
        case .rated(let intensity):
            if intensity.isNewBest {
                return "\(intensity.wholePercent)% of recorded best"
            }
            return "\(intensity.band.title), \(intensity.wholePercent)%"
        case .noRecentBest, .flagged:
            return "Not rated"
        }
    }

    var explanation: String {
        switch self {
        case .rated(let intensity):
            let best = Format.seconds(intensity.best)
            if intensity.isNewBest {
                return "Faster than the best like-for-like run of the last twelve weeks, \(best)."
            }
            let share = "Speed as a share of the best like-for-like run of the last twelve weeks, \(best)."
            if intensity.band.feedsTrends {
                return share
            }
            return share + " Under \(Intensity.sprintFloor)% is a different way of running, so this run stays out of baselines and trends."
        case .noRecentBest:
            return "No earlier like-for-like run in the last twelve weeks to compare with."
        case .flagged:
            return "This run is flagged, so its time is not compared."
        }
    }
}

extension Athlete {
    /// Rates a time against this athlete's saved runs.
    /// - Parameter excluding: the run being rated, when it is already saved.
    func intensityReading(
        time: Double,
        flags: Set<RunFlag>,
        date: Date,
        conditions: RunConditions,
        analysis: String, pose: String, profile: String?, excluding: UUID? = nil
    ) -> IntensityReading {
        if !flags.isEmpty || pose.isEmpty || pose.hasPrefix("synthetic") || analysis.isEmpty || profile == nil {
            return .flagged
        }
        let history = runs.filter { $0.uuid != excluding && $0.analysisVersion == analysis && $0.poseModelID == pose && $0.session?.profileRaw == profile && $0.comparisonEligible }.compactMap { $0.timedRun }
        if let intensity = Intensity.rate(time: time, on: date, against: history, conditions: conditions) {
            return .rated(intensity)
        }
        return .noRecentBest
    }
}

extension Run {
    var comparisonEligible: Bool {
        split20 != nil && flagsRaw.isEmpty && !poseModelID.isEmpty && !poseModelID.hasPrefix("synthetic")
            && !analysisVersion.isEmpty && session != nil
    }

    var timedRun: TimedRun? {
        split20.map { time in
            TimedRun(
                date: date,
                time: time,
                isTrusted: !flags.contains { $0.affectsTiming },
                conditions: conditions
            )
        }
    }

    /// Nil for a guest run or a run without a 20 m time.
    var intensityReading: IntensityReading? {
        guard let athlete, let time = split20 else {
            return nil
        }
        return athlete.intensityReading(time: time, flags: flags, date: date, conditions: conditions, analysis: analysisVersion, pose: poseModelID, profile: session?.profileRaw, excluding: uuid)
    }
}

/// The intensity line on the report, with the sentence that says what it is
/// a percentage of.
struct IntensityRow: View {
    let reading: IntensityReading

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Relative 20 m speed", value: reading.summary)
            Text(reading.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
