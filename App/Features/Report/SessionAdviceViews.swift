import SprintCore
import SwiftUI

extension Athlete {
    /// Reads a just-finished run against this athlete's saved runs: a best,
    /// level with the best, or a drop from today's best. Nil for most runs,
    /// and always for a run whose time is in doubt.
    func sessionAdvice(time: Double, flags: Set<RunFlag>, date: Date, conditions: RunConditions,
                       analysis: String, pose: String, profile: String, excluding: UUID?) -> SessionAdvice? {
        guard flags.isEmpty, !pose.hasPrefix("synthetic"),
              let threshold = MeasuredAccuracy.current.smallestRealChange(of: "20 m time") else {
            return nil
        }
        return SessionRules.advise(
            time: time,
            on: date,
            history: runs.filter { $0.comparisonEligible && $0.uuid != excluding && $0.analysisVersion == analysis &&
                $0.poseModelID == pose && $0.session?.profileRaw == profile }.compactMap { $0.timedRun },
            conditions: conditions,
            smallestRealChange: threshold
        )
    }
}

/// The session rule a run has triggered, shown above the result. It states
/// the signal and the rule; the coach decides.
struct SessionAdviceRow: View {
    let advice: SessionAdvice

    private var symbol: String {
        switch advice {
        case .newBest, .levelWithBest: return "flag.checkered"
        case .droppedOff: return "arrow.down.right"
        }
    }

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(advice.headline)
                    .font(.headline)
                Text(advice.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
        }
        .accessibilityElement(children: .combine)
    }
}
