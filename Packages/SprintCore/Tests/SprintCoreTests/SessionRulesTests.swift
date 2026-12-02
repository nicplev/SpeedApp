import Foundation
import Testing
@testable import SprintCore

@Suite("Session rules")
struct SessionRulesTests {
    static let hour: TimeInterval = 3600
    static let day: TimeInterval = 24 * 3600
    static let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func run(_ time: Double, hoursAgo: Double, trusted: Bool = true) -> TimedRun {
        TimedRun(date: now.addingTimeInterval(-hoursAgo * hour), time: time, isTrusted: trusted)
    }

    /// A best of 3.05 s set last week, then two runs earlier today.
    static let history = [
        run(3.05, hoursAgo: 7 * 24),
        run(3.12, hoursAgo: 1.0),
        run(3.08, hoursAgo: 0.5)
    ]

    static func advise(_ time: Double, history: [TimedRun] = history, noise: Double? = nil) -> SessionAdvice? {
        SessionRules.advise(time: time, on: now, history: history, smallestRealChange: noise)
    }

    @Test("Francis's example: a best on the third run of five ends the set")
    func bestOnThirdRun() throws {
        let advice = try #require(Self.advise(3.01))
        guard case .newBest(let margin, let best, let noiseMeasured) = advice else {
            Issue.record("Expected a new best, got \(advice)")
            return
        }
        #expect(abs(margin - 0.04) < 1e-9)
        #expect(best == 3.05)
        #expect(!noiseMeasured)
        #expect(advice.headline == "New best by 0.04 s")
        #expect(advice.detail.contains("Do not go for another."))
        // With noise unmeasured the margin is not called a real gain.
        #expect(advice.detail.contains("not measured yet"))
    }

    @Test("Nothing on record before today: beating a warm-up run is not a best")
    func noBestBeforeToday() {
        let todayOnly = [Self.run(3.40, hoursAgo: 1.0), Self.run(3.20, hoursAgo: 0.5)]
        #expect(Self.advise(3.05, history: todayOnly) == nil)
    }

    @Test("The same time as shown is level with the best")
    func levelAsShown() {
        // 3.0549 and 3.05 both read 3.05 s on the report.
        #expect(Self.advise(3.0549) == .levelWithBest(best: 3.05))
        #expect(Self.advise(3.0451) == .levelWithBest(best: 3.05))
    }

    @Test("With timing noise measured, a run inside it either way is level with the best")
    func levelWithinNoise() {
        #expect(Self.advise(3.07, noise: 0.03) == .levelWithBest(best: 3.05))
        #expect(Self.advise(3.03, noise: 0.03) == .levelWithBest(best: 3.05))
        #expect(Self.advise(3.00, noise: 0.03) == .newBest(margin: 3.05 - 3.00, best: 3.05, noiseMeasured: true))
        // And the caveat about unmeasured noise goes away.
        #expect(Self.advise(3.00, noise: 0.03)?.detail.contains("not measured yet") == false)
    }

    @Test("A second best in one session is measured against the first")
    func bestAgainstTodaysBest() {
        let withBest = Self.history + [Self.run(3.00, hoursAgo: 0.2)]
        // 3.02 beats last week's 3.05 but not today's 3.00.
        #expect(Self.advise(3.02, history: withBest) == nil)
        #expect(Self.advise(2.97, history: withBest) == .newBest(margin: 3.00 - 2.97, best: 3.00, noiseMeasured: false))
    }

    @Test("Noise unmeasured: only a run under 95% of today's best is a drop")
    func dropBelowSprint() {
        // Today's best is 3.08. 3.20 is 96% of it: no drop called.
        #expect(Self.advise(3.20) == nil)
        // 3.27 is 94%.
        let advice = Self.advise(3.27)
        #expect(advice == .droppedOff(behind: 3.27 - 3.08, todaysBest: 3.08, reason: .belowSprint))
        #expect(advice?.headline == "0.19 s off today's best")
        #expect(advice?.detail.contains("Under 95% of today's best, 3.08 s.") == true)
    }

    @Test("Noise measured: the first run slower than today's best by more than it is a drop")
    func dropBeyondNoise() {
        #expect(Self.advise(3.15, noise: 0.03) == .droppedOff(behind: 3.15 - 3.08, todaysBest: 3.08, reason: .beyondNoise))
        // Within noise of today's best: carry on.
        #expect(Self.advise(3.10, noise: 0.03) == nil)
    }

    @Test("The first run of a session cannot be a drop")
    func firstRunToday() {
        let lastWeekOnly = [Self.run(3.05, hoursAgo: 7 * 24)]
        #expect(Self.advise(3.40, history: lastWeekOnly) == nil)
        // This morning's session is not this evening's.
        let morning = lastWeekOnly + [Self.run(3.06, hoursAgo: 6)]
        #expect(Self.advise(3.40, history: morning) == nil)
    }

    @Test("Flagged runs and later runs are ignored")
    func whatCounts() {
        let history = [
            Self.run(3.05, hoursAgo: 7 * 24),
            Self.run(2.90, hoursAgo: 0.5, trusted: false),
            Self.run(2.80, hoursAgo: -1)
        ]
        // Neither 2.90 (flagged) nor 2.80 (later) is the best to beat, and
        // neither makes this a drop.
        #expect(Self.advise(3.20, history: history) == nil)
        #expect(Self.advise(3.00, history: history) == .newBest(margin: 3.05 - 3.00, best: 3.05, noiseMeasured: false))
    }

    @Test("Accuracy figures are looked up by metric, and are unmeasured for now")
    func accuracyLookup() {
        #expect(MeasuredAccuracy.current.smallestRealChange(of: "20 m time") == nil)
        let measured = MeasuredAccuracy(entries: [
            .init(metric: "20 m time", reference: "Timing gates", sampleSize: 30,
                  bias: 0.01, typicalError: 0.015, smallestRealChange: 0.03, unit: "s")
        ])
        #expect(measured.smallestRealChange(of: "20 m time") == 0.03)
        #expect(measured.smallestRealChange(of: "Step length") == nil)
    }
}
