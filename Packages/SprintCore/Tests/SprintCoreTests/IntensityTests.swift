import Foundation
import Testing
@testable import SprintCore

@Suite("Intensity bands")
struct IntensityTests {
    static let day: TimeInterval = 24 * 3600
    static let today = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func run(_ time: Double, daysAgo: Double, trusted: Bool = true) -> TimedRun {
        TimedRun(date: today.addingTimeInterval(-daysAgo * day), time: time, isTrusted: trusted)
    }

    @Test("A run is rated by time against the recent best")
    func rated() throws {
        let history = [Self.run(3.00, daysAgo: 7), Self.run(3.12, daysAgo: 3)]
        let sprint = try #require(Intensity.rate(time: 3.10, on: Self.today, against: history))
        #expect(sprint.best == 3.00)
        #expect(sprint.wholePercent == 97)
        #expect(sprint.band == .sprint)
        #expect(!sprint.isNewBest)

        let stride = try #require(Intensity.rate(time: 3.20, on: Self.today, against: history))
        #expect(stride.wholePercent == 94)
        #expect(stride.band == .stride)

        let tempo = try #require(Intensity.rate(time: 4.10, on: Self.today, against: history))
        #expect(tempo.wholePercent == 73)
        #expect(tempo.band == .tempo)
    }

    @Test("Francis's own tempo example: a 22 s runner at 30 s is tempo")
    func francisExample() throws {
        let rating = try #require(Intensity.rate(time: 30, on: Self.today, against: [Self.run(22, daysAgo: 10)]))
        #expect(rating.wholePercent == 73)
        #expect(rating.band == .tempo)
    }

    @Test("The band follows the percentage shown")
    func boundaries() {
        #expect(Intensity.band(forPercent: 95) == .sprint)
        #expect(Intensity.band(forPercent: 94) == .stride)
        #expect(Intensity.band(forPercent: 75) == .stride)
        #expect(Intensity.band(forPercent: 74) == .tempo)
        // 94.6% shows as 95% and so reads as a sprint.
        let rating = RunIntensity(percent: 94.6, best: 3)
        #expect(rating.wholePercent == 95)
        #expect(rating.band == .sprint)
    }

    @Test("A faster run than the best reads above 100 and is a new best")
    func newBest() throws {
        let rating = try #require(Intensity.rate(time: 2.95, on: Self.today, against: [Self.run(3.00, daysAgo: 2)]))
        #expect(rating.wholePercent == 102)
        #expect(rating.isNewBest)
        #expect(rating.band == .sprint)
    }

    @Test("A first run has nothing to be a percentage of")
    func firstRun() {
        #expect(Intensity.rate(time: 3.2, on: Self.today, against: []) == nil)
    }

    @Test("Later runs, flagged runs and runs older than twelve weeks do not set the best")
    func whatCounts() throws {
        let history = [
            Self.run(2.80, daysAgo: -1),               // tomorrow
            Self.run(2.85, daysAgo: 5, trusted: false), // flagged
            Self.run(2.90, daysAgo: 100),              // last season
            Self.run(3.05, daysAgo: 20)
        ]
        #expect(Intensity.recentBest(before: Self.today, in: history) == 3.05)
        // With only the old run to go on there is no recent best.
        #expect(Intensity.rate(time: 3.0, on: Self.today, against: [Self.run(2.90, daysAgo: 100)]) == nil)
        // A run at the very same moment is not "earlier".
        #expect(Intensity.recentBest(before: Self.today, in: [Self.run(3.0, daysAgo: 0)]) == nil)
    }

    @Test("A rating does not change when the athlete later improves")
    func stable() throws {
        let earlier = [Self.run(3.10, daysAgo: 30)]
        let then = Self.today.addingTimeInterval(-20 * Self.day)
        let before = try #require(Intensity.rate(time: 3.15, on: then, against: earlier))
        let withLaterBest = try #require(Intensity.rate(time: 3.15, on: then, against: earlier + [Self.run(2.90, daysAgo: 1)]))
        #expect(before == withLaterBest)
    }

    @Test("Only a sprint feeds baselines and trends")
    func feedsTrends() {
        #expect(IntensityBand.sprint.feedsTrends)
        #expect(!IntensityBand.stride.feedsTrends)
        #expect(!IntensityBand.tempo.feedsTrends)
    }

    @Test("Flags that put the time in doubt")
    func flags() {
        #expect(RunFlag.phoneMoved.affectsTiming)
        #expect(RunFlag.framesDropped.affectsTiming)
        #expect(RunFlag.speedCurveMismatch.affectsTiming)
        #expect(!RunFlag.singleLineCalibration.affectsTiming)
        #expect(!RunFlag.lowLight.affectsTiming)
    }
}
