import Foundation
import Testing
@testable import SprintCore

/// The brief's worked example (section 8). These are the Phase 5 exit check:
/// the formula must reproduce 65 / 54 / 44 / 52 and 52 / 82 / 66 / 74 exactly.
@Suite("PSR formula 1.0-draft")
struct PSRFormulaTests {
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
        let scores = PSRFormula.score(Self.first10, split: .first10)
        #expect(scores.economy.score == 65)
        #expect(scores.projection.score == 54)
        #expect(scores.switching.score == 44)
        #expect(scores.reactivity.score == 52)
        #expect(scores.formulaVersion == "1.0-draft")
    }

    @Test("10 to 20 m scores match the brief")
    func secondSplit() {
        let scores = PSRFormula.score(Self.second10, split: .second10)
        #expect(scores.economy.score == 52)
        #expect(scores.projection.score == 82)
        #expect(scores.switching.score == 66)
        #expect(scores.reactivity.score == 74)
    }

    @Test("Sub-scores match the brief's worked detail")
    func subScores() {
        let scores = PSRFormula.score(Self.first10, split: .first10)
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
        #expect(PSRFormula.score(Self.first10, split: .first10).limiter == .switching)
        #expect(PSRFormula.score(Self.second10, split: .second10).limiter == .economy)
        #expect(PSRFormula.score(Self.first10, split: .first10).strongest == .economy)
        #expect(PSRFormula.score(Self.second10, split: .second10).strongest == .projection)
    }

    @Test("Values beyond an anchor are clamped")
    func clamping() {
        // Flight to contact of 1.4 is past the 1.2 anchor, so it scores 100.
        let scores = PSRFormula.score(Self.second10, split: .second10)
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
        let before = PSRFormula.score(Self.first10, split: .first10)
        let after = PSRFormula.score(Self.second10, split: .second10)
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
        let before = PSRFormula.score(Self.first10, split: .first10)
        let after = PSRFormula.score(worse, split: .second10)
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
        #expect(PSRFormula.score(inputs, split: .first10).economy.score == 65)
    }

    @Test("Strategy line describes where speed comes from")
    func strategy() {
        #expect(PSRFormula.score(Self.first10, split: .first10).strategy == .lengthLed)
        #expect(PSRFormula.strategy(stepLengthScore: 40, stepFrequencyScore: 70) == .rateLed)
        #expect(PSRFormula.strategy(stepLengthScore: 55, stepFrequencyScore: 50) == .balanced)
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
