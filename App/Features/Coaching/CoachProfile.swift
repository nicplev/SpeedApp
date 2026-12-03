import Foundation
import SprintCore

enum SprintPhase: String, CaseIterable, Codable {
    case start5, five10, ten20
    var label: String {
        switch self {
        case .start5: return "Movement start to 5 m"
        case .five10: return "5–10 m"
        case .ten20: return "10–20 m"
        }
    }
    var experiment: String {
        switch self {
        case .start5: return "Repeat the same start setup. Film the first steps side-on and compare one start cue at a time."
        case .five10: return "Place markers at 5 and 10 m. Review the transition between them, then repeat with one cue agreed with the athlete."
        case .ten20: return "Keep the run-off clear. Ask the athlete to sprint through the 20 m line and compare the final segment on the next rep."
        }
    }
}

struct PhaseComparison: Codable, Equatable {
    let phase: SprintPhase
    let latestMS: Int
    let medianMS: Int
    let priorCount: Int
    var difference: Int { latestMS - medianMS }
}

struct StationAngle: Codable, Hashable {
    let joint: LimbJoint
    let side: LimbSide
    let degrees: Int
}

struct ProfileEvidence: Codable, Equatable {
    var version = 1
    let phases: [PhaseComparison]
    var anglesAt5m: [StationAngle] = []
}

struct CoachProfile {
    let latest: Run?
    let prior: [Run]
    let phases: [PhaseComparison]
    let explanation: String?

    init(runs: [Run]) {
        let ordered = runs.sorted { $0.date > $1.date }
        latest = ordered.first
        guard let run = ordered.first else {
            prior = []; phases = []; explanation = "Save a sprint to this athlete to start a profile."; return
        }
        guard run.comparisonEligible, Self.splits(run) != nil else {
            prior = []; phases = []
            explanation = "The latest run needs a complete, unflagged physical sprint with three ordered split times and a recorded capture profile."
            return
        }
        let conditions = run.conditions
        guard conditions.start != nil, conditions.surface != nil, conditions.footwear != nil, conditions.wind != nil else {
            prior = []; phases = []
            explanation = "Record start type, surface, footwear and wind on the latest run to compare it with earlier sprints."
            return
        }
        let matched = ordered.dropFirst().filter {
            $0.date < run.date && run.date.timeIntervalSince($0.date) <= 84 * 86400 &&
            $0.comparisonEligible && $0.conditions == conditions && $0.analysisVersion == run.analysisVersion &&
            $0.poseModelID == run.poseModelID && $0.session?.profileRaw == run.session?.profileRaw && Self.splits($0) != nil
        }
        prior = Array(matched.prefix(8))
        guard prior.count >= 2, let current = Self.splits(run) else {
            phases = []
            explanation = "This profile needs two earlier comparable sprints. \(prior.count) matched the latest run in the last 12 weeks."
            return
        }
        let histories = prior.compactMap(Self.splits)
        phases = SprintPhase.allCases.enumerated().map { index, phase in
            let values = histories.map { $0[index] }.sorted()
            let median = (values[(values.count-1)/2] + values[values.count/2]) / 2
            return PhaseComparison(phase: phase, latestMS: Int((current[index]*1000).rounded()),
                medianMS: Int((median*1000).rounded()), priorCount: values.count)
        }
        explanation = nil
    }

    private static func splits(_ run: Run) -> [Double]? {
        guard let five = run.split5, let ten = run.split10, let twenty = run.split20,
              five > 0, ten > five, twenty > ten, twenty < 60 else { return nil }
        return [five, ten-five, twenty-ten]
    }

    static func angleContext(track: PoseTrack, timing: TimingResult) -> [StationAngle] {
        guard let i = MovementReview.stationFrame(5, track: track, timing: timing) else { return [] }
        return LimbJoint.allCases.flatMap { joint in
            LimbSide.allCases.compactMap { side in
                ProjectedAngles.reading(track.frames[i], joint: joint, side: side).map {
                    StationAngle(joint: joint, side: side, degrees: Int($0.degrees.rounded()))
                }
            }
        }
    }
}

enum SessionExperiment: String, CaseIterable, Codable {
    case start5, five10, ten20, repeatProtocol
    var text: String {
        SprintPhase(rawValue: rawValue)?.experiment ?? "Repeat the same setup and compare the next complete set of splits."
    }
}

/// The model can select evidence and experiments. The device supplies every number and interpretation.
struct CoachDraft: Codable, Equatable {
    let strength: SprintPhase?
    let priority: SprintPhase?
    let experiment: SessionExperiment
    let inspect: LimbJoint?

    func valid(for facts: ProfileEvidence) -> Bool {
        func allowed(_ phase: SprintPhase?, faster: Bool) -> Bool {
            let candidates = facts.phases.filter { faster ? $0.difference < 0 : $0.difference > 0 }
            return phase.map { p in candidates.contains { $0.phase == p } } ?? candidates.isEmpty
        }
        return allowed(strength, faster: true) && allowed(priority, faster: false) &&
            (experiment == .repeatProtocol || experiment.rawValue == priority?.rawValue) &&
            (inspect.map { j in facts.anglesAt5m.contains { $0.joint == j } } ?? true)
    }
}
