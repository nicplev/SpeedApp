import Foundation
import Testing
@testable import SprintCore

@Suite("Run context")
struct RunContextTests {
    static let day: TimeInterval = 24 * 3600
    static let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func run(_ time: Double, daysAgo: Double, _ conditions: RunConditions) -> TimedRun {
        TimedRun(date: now.addingTimeInterval(-daysAgo * day), time: time, conditions: conditions)
    }

    static let blocksOnTrack = RunConditions(start: .blocks, surface: .track, footwear: .spikes, wind: .still)
    static let standingOnTrack = RunConditions(start: .standing, surface: .track, footwear: .spikes, wind: .still)
    static let standingOnGrass = RunConditions(start: .standing, surface: .grass, footwear: .boots, wind: .still)

    @Test("Like with like: same start, surface and footwear")
    func comparable() {
        #expect(Self.blocksOnTrack.isComparable(with: Self.blocksOnTrack))
        #expect(!Self.blocksOnTrack.isComparable(with: Self.standingOnTrack))
        #expect(!Self.standingOnTrack.isComparable(with: Self.standingOnGrass))
        // Wind does not split runs into groups.
        var windy = Self.blocksOnTrack
        windy.wind = .head
        #expect(windy.isComparable(with: Self.blocksOnTrack))
    }

    @Test("A run with nothing recorded compares with anything")
    func unrecorded() {
        #expect(RunConditions().isEmpty)
        #expect(RunConditions().isComparable(with: Self.blocksOnTrack))
        #expect(Self.blocksOnTrack.isComparable(with: RunConditions(surface: .track)))
        #expect(!Self.blocksOnTrack.isComparable(with: RunConditions(surface: .grass)))
    }

    @Test("A tailwind run cannot be the best for a still-air run, only for another tailwind run")
    func windAided() {
        var tail = Self.standingOnTrack
        tail.wind = .tail
        #expect(tail.isWindAided)
        #expect(!Self.standingOnTrack.acceptsAsBest(tail))
        #expect(tail.acceptsAsBest(tail))
        #expect(tail.acceptsAsBest(Self.standingOnTrack))
        var head = Self.standingOnTrack
        head.wind = .head
        #expect(Self.standingOnTrack.acceptsAsBest(head))
    }

    @Test("A run is rated only against like-for-like runs")
    func ratedLikeForLike() throws {
        var tail = Self.standingOnTrack
        tail.wind = .tail
        let history = [
            Self.run(2.95, daysAgo: 10, Self.blocksOnTrack),
            Self.run(3.10, daysAgo: 8, Self.standingOnTrack),
            Self.run(3.00, daysAgo: 6, tail),
            Self.run(3.30, daysAgo: 4, Self.standingOnGrass)
        ]
        // Standing on the track in still air: the best to beat is 3.10, not
        // the blocks run or the tailwind run.
        let standing = try #require(Intensity.rate(time: 3.12, on: Self.now, against: history, conditions: Self.standingOnTrack))
        #expect(standing.best == 3.10)
        #expect(standing.band == .sprint)
        // The same time on grass is measured against the grass run.
        let grass = try #require(Intensity.rate(time: 3.12, on: Self.now, against: history, conditions: Self.standingOnGrass))
        #expect(grass.best == 3.30)
        #expect(grass.isNewBest)
        // A tailwind run is measured against the tailwind run too.
        let aided = try #require(Intensity.rate(time: 3.12, on: Self.now, against: history, conditions: tail))
        #expect(aided.best == 3.00)
        // With nothing recorded, every run counts except the tailwind one.
        let plain = try #require(Intensity.rate(time: 3.12, on: Self.now, against: history))
        #expect(plain.best == 2.95)
    }

    @Test("First run from blocks has no best, whatever the standing runs say")
    func firstOfItsKind() {
        let history = [Self.run(3.10, daysAgo: 8, Self.standingOnTrack)]
        #expect(Intensity.rate(time: 2.98, on: Self.now, against: history, conditions: Self.blocksOnTrack) == nil)
    }

    @Test("Session rules use like-for-like runs only")
    func sessionRules() {
        let hour = 3600.0
        let history = [
            Self.run(3.10, daysAgo: 7, Self.standingOnTrack),
            TimedRun(date: Self.now.addingTimeInterval(-0.5 * hour), time: 2.95, conditions: Self.blocksOnTrack)
        ]
        // A standing 3.20 after a blocks 2.95 today is not a drop: the two
        // are not comparable, and there is no earlier standing run today.
        #expect(SessionRules.advise(time: 3.20, on: Self.now, history: history, conditions: Self.standingOnTrack, smallestRealChange: nil) == nil)
        // A standing 3.05 beats the standing best.
        #expect(SessionRules.advise(time: 3.05, on: Self.now, history: history, conditions: Self.standingOnTrack, smallestRealChange: nil)
            == .newBest(margin: 3.10 - 3.05, best: 3.10, noiseMeasured: false))
    }

    @Test("Summary lists what was recorded, in a fixed order")
    func summary() {
        #expect(Self.blocksOnTrack.summary == "Blocks, Track, Spikes, Still or indoors")
        #expect(RunConditions(surface: .grass, wind: .head).summary == "Grass, Headwind")
        #expect(RunConditions().summary == "")
    }

    @Test("Raw values are stable: they are what is stored")
    func rawValues() {
        #expect(StartType.allCases.map { $0.rawValue } == ["standing", "threePoint", "fourPoint", "blocks"])
        #expect(RunSurface.allCases.map { $0.rawValue } == ["track", "grass", "turf", "indoor"])
        #expect(Footwear.allCases.map { $0.rawValue } == ["spikes", "flats", "boots"])
        #expect(Wind.allCases.map { $0.rawValue } == ["still", "tail", "head", "cross"])
        #expect(RunFeel.allCases.map { $0.rawValue } == ["smooth", "normal", "forced"])
    }
}
