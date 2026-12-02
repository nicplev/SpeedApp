import Foundation
import Testing
@testable import SprintCore

/// The reference races are typed in from a scanned table, so these check the
/// table against itself: a mistyped split shows up as an impossible segment.
@Suite("Reference races")
struct ReferenceDataTests {
    @Test("Every race has ten rising splits and plausible segments")
    func splitsAreConsistent() {
        #expect(ReferenceData.rome1987.count == 6)
        for race in ReferenceData.rome1987 {
            #expect(race.splits.count == 10, "\(race.id)")
            // First 10 m includes the reaction and the start.
            #expect((1.7...2.3).contains(race.splits[0]), "\(race.id)")
            for distance in stride(from: 10, to: 100, by: 10) {
                let segment = race.segment(from: distance, to: distance + 10) ?? 0
                #expect((0.80...1.30).contains(segment), "\(race.id) \(distance) m")
            }
        }
    }

    @Test("Step count, step length and step rate agree with each other")
    func stepFiguresAgree() {
        for race in ReferenceData.rome1987 {
            // Steps times length is the race distance.
            #expect(abs(race.stepCount * race.stepLength - 100) < 0.5, "\(race.id)")
            // The source divides the steps by the whole race time, with
            // the reaction time in it.
            #expect(abs(race.stepCount / race.stepFrequency - race.time) < 0.03, "\(race.id)")
        }
    }

    @Test("Figures quoted in the source")
    func quotedFigures() throws {
        let final = try #require(ReferenceData.rome1987.first)
        #expect(final.time == 9.83)
        // "Fastest 10 m section: 50-60 m, 0.83 s."
        #expect(abs((final.fastestSegment ?? 0) - 0.83) < 0.005)
        #expect(abs((final.segment(from: 50, to: 60) ?? 0) - 0.83) < 0.005)
        #expect(abs((final.segment10to20 ?? 0) - 1.01) < 0.005)
        #expect(final.segment(from: 0, to: 30) == 3.80)
        #expect(final.segment(from: 15, to: 20) == nil)
        #expect(final.segment(from: 90, to: 110) == nil)
    }

    @Test("The 10 to 20 m ladder runs fastest first and leaves out the doubtful split")
    func ladder() {
        let ladder = ReferenceData.segment10to20Ladder
        #expect(ladder.count == 5)
        #expect(ladder.first?.athlete == "Ben Johnson")
        #expect(!ladder.contains { $0.athlete == "Angela Phipps" })
        let times = ladder.compactMap { $0.segment10to20 }
        #expect(times == times.sorted())
        #expect(abs((ReferenceData.fastestSpeed10to20 ?? 0) - 9.90) < 0.01)
    }

    @Test("The fastest start is about 5.8 m/s from first pressure on the blocks")
    func fastestStart() {
        // Johnson's semi-final: 1.84 s less 0.127 s reaction.
        #expect(abs((ReferenceData.fastestSpeed0to10FromFirstPressure ?? 0) - 5.84) < 0.01)
    }
}
