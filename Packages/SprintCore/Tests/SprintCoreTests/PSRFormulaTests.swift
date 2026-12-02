import Foundation
import Testing
@testable import SprintCore

/// The brief's worked example (section 8). These are the Phase 5 exit check:
/// the formula must reproduce 65 / 54 / 44 / 52 and 52 / 82 / 66 / 74 exactly.
/// The example is scored with the brief's own anchors, version 1.0-draft.
@Suite("PSR formula 1.0-draft")
struct PSRFormulaTests {
    static func brief(_ inputs: SplitInputs, _ split: SprintSplit) -> SplitScores {
        PSRFormula.score(inputs, split: split, version: .brief)
    }

    static func hundredths(_ value: Int) -> Decimal {
        Decimal(value) / Decimal(100)
    }

    static let first10 = SplitInputs(
        contactTimeMs: 146,
        flightToContact: hundredths(80),
        verticalOscillationCm: hundredths(460),
        stepLengthM: hundredths(167),
        contactPositionCm: 10,
        stepFrequency: hundredths(377),
        averageSpeed: hundredths(629),
        flightTimeMs: 117
    )

    static let second10 = SplitInputs(
        contactTimeMs: 113,
        flightToContact: hundredths(140),
        verticalOscillationCm: hundredths(560),
        stepLengthM: hundredths(200),
        contactPositionCm: 4,
        stepFrequency: hundredths(362),
        averageSpeed: hundredths(725),
        flightTimeMs: 158
    )

    @Test("0 to 10 m scores match the brief")
    func firstSplit() {
        let scores = Self.brief(Self.first10, .first10)
        #expect(scores.economy.score == 65)
        #expect(scores.projection.score == 54)
        #expect(scores.switching.score == 44)
        #expect(scores.reactivity.score == 52)
        #expect(scores.formulaVersion == "1.0-draft")
    }

    @Test("10 to 20 m scores match the brief")
    func secondSplit() {
        let scores = Self.brief(Self.second10, .second10)
        #expect(scores.economy.score == 52)
        #expect(scores.projection.score == 82)
        #expect(scores.switching.score == 66)
        #expect(scores.reactivity.score == 74)
    }

    @Test("Sub-scores match the brief's worked detail")
    func subScores() {
        let scores = Self.brief(Self.first10, .first10)
        // Reactivity: contact 38, ratio 50, oscillation 68.
        #expect(scores.reactivity.subScores.map { $0.score } == [38, 50, 68])
        // Projection: step length 56, contact position 50.
        #expect(scores.projection.subScores.map { $0.score } == [56, 50])
        // Switching: frequency 39, ratio 50.
        #expect(scores.switching.subScores.map { $0.score } == [39, 50])
        // Economy: speed 76, then contact 38 and oscillation 68.
        #expect(scores.economy.subScores.map { $0.score } == [76, 38, 68])
    }

    @Test("Limiter is Switching at 0 to 10 m and Economy at 10 to 20 m")
    func limiters() {
        #expect(Self.brief(Self.first10, .first10).limiter == .switching)
        #expect(Self.brief(Self.second10, .second10).limiter == .economy)
        #expect(Self.brief(Self.first10, .first10).strongest == .economy)
        #expect(Self.brief(Self.second10, .second10).strongest == .projection)
    }

    @Test("Values beyond an anchor are clamped")
    func clamping() {
        // Flight to contact of 1.4 is past the 1.2 anchor, so it scores 100.
        let scores = Self.brief(Self.second10, .second10)
        #expect(scores.switching.subScores[1].score == 100)
        #expect(PSRFormula.contactTime.score(of: 60) == 100)
        #expect(PSRFormula.contactTime.score(of: 250) == 0)
    }

    @Test("Exact halves round up")
    func halves() {
        #expect(PSRFormula.roundHalfUp(Decimal(535) / Decimal(10)) == 54)
        #expect(PSRFormula.roundHalfUp(Decimal(655) / Decimal(10)) == 66)
        #expect(PSRFormula.roundHalfUp(Decimal(534) / Decimal(10)) == 53)
    }

    @Test("No over-projection flag in the worked example")
    func noFlagInExample() {
        let before = Self.brief(Self.first10, .first10)
        let after = Self.brief(Self.second10, .second10)
        let flag = PSRFormula.overProjectionFlag(
            previous: Self.first10,
            previousScores: before,
            current: Self.second10,
            currentScores: after
        )
        #expect(flag == nil)
    }

    @Test("Over-projection flag names the metric that got worse")
    func flagRaised() {
        var worse = Self.second10
        worse.contactPositionCm = 16
        // Step length long enough that projection still rises.
        worse.stepLengthM = Self.hundredths(220)
        let before = Self.brief(Self.first10, .first10)
        let after = Self.brief(worse, .second10)
        #expect(after.projection.score > before.projection.score)
        let flag = PSRFormula.overProjectionFlag(
            previous: Self.first10,
            previousScores: before,
            current: worse,
            currentScores: after
        )
        #expect(flag?.message == "Projection up, but contact 6 cm further ahead. Check over-projection.")
    }

    @Test("Inputs built from measurements use the rounded report values")
    func inputsFromMeasurements() {
        let inputs = SplitInputs(
            contactTime: 0.1461,
            flightTime: 0.1168,
            verticalOscillation: 0.0461,
            stepLength: 1.668,
            contactPosition: 0.099,
            stepFrequency: 3.7705,
            averageSpeed: 6.2893
        )
        #expect(inputs.contactTimeMs == 146)
        #expect(inputs.flightTimeMs == 117)
        #expect(inputs.flightToContact == Self.hundredths(80))
        #expect(inputs.verticalOscillationCm == Self.hundredths(460))
        #expect(inputs.stepLengthM == Self.hundredths(167))
        #expect(inputs.contactPositionCm == 10)
        #expect(inputs.stepFrequency == Self.hundredths(377))
        #expect(inputs.averageSpeed == Self.hundredths(629))
        #expect(Self.brief(inputs, .first10).economy.score == 65)
    }

    @Test("Strategy line describes where speed comes from")
    func strategy() {
        #expect(Self.brief(Self.first10, .first10).strategy == .lengthLed)
        #expect(PSRFormula.strategy(stepLengthScore: 40, stepFrequencyScore: 70) == .rateLed)
        #expect(PSRFormula.strategy(stepLengthScore: 55, stepFrequencyScore: 50) == .balanced)
    }
}

/// Version 1.1-draft: the two 0 to 10 m anchors moved to where the Rome 1987
/// race analyses put world-class sprinting.
@Suite("PSR formula 1.1-draft")
struct PSRFormulaCurrentTests {
    @Test("New runs are scored with 1.1-draft")
    func version() {
        #expect(PSRFormula.version == "1.1-draft")
        let scores = PSRFormula.score(PSRFormulaTests.first10, split: .first10)
        #expect(scores.formulaVersion == "1.1-draft")
    }

    @Test("0 to 10 m speed is scored from 4 to 6 m/s, step length from 1.0 to 1.5 m")
    func firstSplitAnchors() {
        let rows = PSRFormula.rows(for: .first10)
        let speed = rows.first { $0.name == "Average speed" }
        #expect(speed?.anchor.zeroAt == 4)
        #expect(speed?.anchor.hundredAt == 6)
        let length = rows.first { $0.name == "Step length" }
        #expect(length?.anchor.zeroAt == 1)
        #expect(length?.anchor.hundredAt == Decimal(15) / Decimal(10))
    }

    @Test("10 to 20 m anchors are the brief's")
    func secondSplitUnchanged() {
        #expect(PSRFormula.rows(for: .second10) == PSRFormula.rows(for: .second10, version: .brief))
        let current = PSRFormula.score(PSRFormulaTests.second10, split: .second10)
        let brief = PSRFormula.score(PSRFormulaTests.second10, split: .second10, version: .brief)
        #expect(current.all.map { $0.score } == brief.all.map { $0.score })
    }

    @Test("A club-level first 10 m lands mid-scale, not near the bottom")
    func clubLevelStart() {
        // 10 m in 2.00 s with 1.25 m steps at 4.0 steps a second.
        let inputs = SplitInputs(
            contactTimeMs: 160,
            flightToContact: PSRFormulaTests.hundredths(56),
            verticalOscillationCm: 5,
            stepLengthM: PSRFormulaTests.hundredths(125),
            contactPositionCm: 5,
            stepFrequency: 4,
            averageSpeed: 5
        )
        let current = PSRFormula.score(inputs, split: .first10)
        let brief = PSRFormula.score(inputs, split: .first10, version: .brief)
        // Speed: 50 now, 33 under the brief. Step length: 50 now, 21 before.
        #expect(current.economy.subScores[0].score == 50)
        #expect(brief.economy.subScores[0].score == 33)
        #expect(current.projection.subScores[0].score == 50)
        #expect(brief.projection.subScores[0].score == 21)
        // Under the brief's anchors this athlete read as rate-led only
        // because the step length scale could not be climbed.
        #expect(brief.strategy == .rateLed)
        #expect(current.strategy == .balanced)
    }

    @Test("The speed ceilings sit at world-class sprinting, not beyond it")
    func ceilingsAgainstReferenceRaces() throws {
        let fastestStart = try #require(ReferenceData.fastestSpeed0to10FromFirstPressure)
        let fastestSecond10 = try #require(ReferenceData.fastestSpeed10to20)
        let first = NSDecimalNumber(decimal: PSRFormula.speed(for: .first10).hundredAt).doubleValue
        let second = NSDecimalNumber(decimal: PSRFormula.speed(for: .second10).hundredAt).doubleValue
        // The app's clock starts a little after first pressure on the
        // blocks, so its 0 to 10 m speed reads slightly higher. Allow 10%.
        #expect(first <= fastestStart * 1.10)
        #expect(first >= fastestStart * 0.95)
        #expect(second <= fastestSecond10)
        #expect(second >= fastestSecond10 * 0.90)
        // The brief's 7.0 m/s was a fifth beyond the fastest start on record here.
        let briefFirst = NSDecimalNumber(decimal: PSRFormula.speed(for: .first10, version: .brief).hundredAt).doubleValue
        #expect(briefFirst > fastestStart * 1.15)
    }
}

@Suite("Formula screen data")
struct FormulaRowTests {
    @Test("The formula screen lists every sub-score with its weight")
    func rows() {
        let rows = PSRFormula.rows(for: .second10)
        #expect(rows.count == 10)
        let economy = rows.filter { $0.quality == .economy }
        #expect(economy.map { $0.name } == ["Average speed", "Ground contact time", "Vertical oscillation"])
        // 10 to 20 m speed is scored from 5.5 to 9.5 m/s.
        #expect(economy[0].anchor.zeroAt == Decimal(55) / Decimal(10))
        #expect(economy[0].anchor.hundredAt == Decimal(95) / Decimal(10))
        let weights = economy.reduce(Decimal(0)) { $0 + $1.weight }
        #expect(weights == 1)
    }
}
