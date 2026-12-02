import Foundation

// The PSR formula. Version 1.0-draft is transcribed from section 8 of the
// product brief. Version 1.1-draft moves two anchors that published race
// data shows nobody can reach (see `FormulaVersion`).
//
// Every score is a weighted mean of sub-scores. Every sub-score is a straight
// line between two anchors: 0 at one, 100 at the other, clamped outside.
// Anchors and weights are draft starting values, not published norms. They
// are to be recalibrated on real runs, and the version string changes when
// they do.
//
// The arithmetic uses Decimal, not Double. Two of the worked-example scores
// land exactly on a half (53.5 and 65.5), and binary floating point could
// round those either way.

public enum SprintSplit: String, Sendable, Codable, Hashable, CaseIterable {
    case first10 = "0-10 m"
    case second10 = "10-20 m"

    public var range: Range<Double> {
        switch self {
        case .first10: return 0..<10
        case .second10: return 10..<20
        }
    }
}

/// The anchor sets the formula has had. Old versions stay so a saved score
/// can be reproduced and the brief's worked example keeps passing.
public enum FormulaVersion: String, Sendable, Codable, Hashable, CaseIterable {
    /// As written in the brief.
    case brief = "1.0-draft"
    /// Two anchors moved for the 0 to 10 m split, after checking the brief's
    /// values against the Rome 1987 race analyses in `ReferenceData`:
    ///
    /// - Average speed scored 100 at 7.0 m/s, which is 10 m in 1.43 s.
    ///   Johnson's fastest 10 m there was 1.84 s from the gun, 1.71 s from
    ///   first pressure on the blocks: 5.8 m/s. The app's clock starts a
    ///   little later than that, so the same start would read about 6 m/s.
    ///   Now 100 at 6.0 m/s.
    /// - Step length scored 100 at 2.2 m. Johnson and Lewis each covered
    ///   the first 10 m in about 1.7 s from first pressure. At their race
    ///   average of 4.4 to 4.5 steps a second that is seven or eight steps
    ///   of about 1.3 m, a little longer if the first steps are slower.
    ///   Now 100 at 1.5 m.
    ///
    /// The 10 to 20 m anchors are unchanged. They sit where the same data
    /// puts world-class sprinting: 9.6 to 9.9 m/s, and about 2.2 m a step
    /// for Lewis.
    case draft1_1 = "1.1-draft"

    public static let current: FormulaVersion = .draft1_1
}

public enum Quality: String, Sendable, Codable, Hashable, CaseIterable {
    case economy = "Economy"
    case projection = "Projection"
    case switching = "Switching"
    case reactivity = "Reactivity"
}

/// The split averages the formula reads. All values are the rounded numbers
/// shown on the report, so a coach can reproduce any score by hand.
public struct SplitInputs: Sendable, Hashable, Codable {
    /// Ground contact time, milliseconds.
    public var contactTimeMs: Decimal
    /// Flight time divided by contact time.
    public var flightToContact: Decimal
    /// Vertical oscillation of the hip, centimetres.
    public var verticalOscillationCm: Decimal
    /// Step length, metres.
    public var stepLengthM: Decimal
    /// Foot position at touchdown relative to the hip, centimetres. Positive
    /// is ahead of the hip.
    public var contactPositionCm: Decimal
    /// Steps per second.
    public var stepFrequency: Decimal
    /// Average speed over the split, metres per second.
    public var averageSpeed: Decimal
    /// Flight time, milliseconds. Used only by the over-projection flag.
    public var flightTimeMs: Decimal?
    /// Trunk rotation, degrees. Used only by the over-projection flag.
    public var trunkRotationDeg: Decimal?

    public init(
        contactTimeMs: Decimal,
        flightToContact: Decimal,
        verticalOscillationCm: Decimal,
        stepLengthM: Decimal,
        contactPositionCm: Decimal,
        stepFrequency: Decimal,
        averageSpeed: Decimal,
        flightTimeMs: Decimal? = nil,
        trunkRotationDeg: Decimal? = nil
    ) {
        self.contactTimeMs = contactTimeMs
        self.flightToContact = flightToContact
        self.verticalOscillationCm = verticalOscillationCm
        self.stepLengthM = stepLengthM
        self.contactPositionCm = contactPositionCm
        self.stepFrequency = stepFrequency
        self.averageSpeed = averageSpeed
        self.flightTimeMs = flightTimeMs
        self.trunkRotationDeg = trunkRotationDeg
    }

    /// Builds inputs from measured values, rounding each to the precision the
    /// report shows: contact and flight to 1 ms, ratio and step length and
    /// frequency and speed to 0.01, oscillation to 0.1 cm, contact position
    /// to 1 cm.
    public init(
        contactTime: Double,
        flightTime: Double,
        verticalOscillation: Double,
        stepLength: Double,
        contactPosition: Double,
        stepFrequency: Double,
        averageSpeed: Double,
        trunkRotationDeg: Double? = nil
    ) {
        let contactMs = PSRFormula.decimal(contactTime * 1000, places: 0)
        let flightMs = PSRFormula.decimal(flightTime * 1000, places: 0)
        self.contactTimeMs = contactMs
        self.flightTimeMs = flightMs
        self.flightToContact = contactTime > 0
            ? PSRFormula.decimal(flightTime / contactTime, places: 2)
            : 0
        self.verticalOscillationCm = PSRFormula.decimal(verticalOscillation * 100, places: 1)
        self.stepLengthM = PSRFormula.decimal(stepLength, places: 2)
        self.contactPositionCm = PSRFormula.decimal(contactPosition * 100, places: 0)
        self.stepFrequency = PSRFormula.decimal(stepFrequency, places: 2)
        self.averageSpeed = PSRFormula.decimal(averageSpeed, places: 2)
        self.trunkRotationDeg = trunkRotationDeg.map { PSRFormula.decimal($0, places: 1) }
    }
}

/// The two ends of a sub-score's straight line.
public struct Anchor: Sendable, Hashable, Codable {
    /// The raw value that scores 0.
    public let zeroAt: Decimal
    /// The raw value that scores 100.
    public let hundredAt: Decimal

    public init(zeroAt: Decimal, hundredAt: Decimal) {
        self.zeroAt = zeroAt
        self.hundredAt = hundredAt
    }

    /// How far `value` is from the 0 anchor towards the 100 anchor, as a
    /// clamped fraction kept in two parts. Keeping numerator and denominator
    /// apart lets weighted sums multiply before they divide, which keeps
    /// exact halves exact.
    func fraction(of value: Decimal) -> (numerator: Decimal, denominator: Decimal) {
        var span = hundredAt - zeroAt
        var distance = value - zeroAt
        if span < 0 {
            span = -span
            distance = -distance
        }
        if distance < 0 {
            distance = 0
        }
        if distance > span {
            distance = span
        }
        return (distance, span)
    }

    /// The sub-score from 0 to 100, unrounded.
    func score(of value: Decimal) -> Decimal {
        let part = fraction(of: value)
        guard part.denominator != 0 else {
            return 0
        }
        return 100 * part.numerator / part.denominator
    }
}

public struct SubScore: Sendable, Hashable, Codable, Identifiable {
    public let name: String
    /// The raw metric, as shown on the report.
    public let value: Decimal
    public let unit: String
    /// Share of the parent score, 0 to 1.
    public let weight: Decimal
    public let anchor: Anchor
    /// Rounded to a whole number for display. The parent score is computed
    /// from the unrounded value.
    public let score: Int

    public var id: String { name }
}

public struct QualityScore: Sendable, Hashable, Codable {
    public let quality: Quality
    public let score: Int
    /// The raw metrics behind the score. Never show the score without these.
    public let subScores: [SubScore]
}

/// A plain description of where the athlete's speed comes from. It is a
/// description, not a rating: longer steps and faster turnover are both
/// valid ways to reach the same speed.
public enum StepStrategy: String, Sendable, Codable, Hashable {
    case lengthLed
    case rateLed
    case balanced

    public var sentence: String {
        switch self {
        case .lengthLed: return "Speed here comes more from step length than step rate."
        case .rateLed: return "Speed here comes more from step rate than step length."
        case .balanced: return "Step length and step rate contribute about equally."
        }
    }
}

public struct SplitScores: Sendable, Hashable, Codable {
    public let split: SprintSplit
    public let formulaVersion: String
    public let economy: QualityScore
    public let projection: QualityScore
    public let switching: QualityScore
    public let reactivity: QualityScore
    public let strategy: StepStrategy

    public var all: [QualityScore] {
        [economy, projection, switching, reactivity]
    }

    /// Highest score. Ties go to the first in report order.
    public var strongest: Quality {
        var best = economy
        for candidate in all where candidate.score > best.score {
            best = candidate
        }
        return best.quality
    }

    /// Lowest score. Ties go to the first in report order.
    public var limiter: Quality {
        var worst = economy
        for candidate in all where candidate.score < worst.score {
            worst = candidate
        }
        return worst.quality
    }
}

/// One line of the formula as the in-app formula screen shows it.
public struct FormulaRow: Sendable, Hashable, Identifiable {
    public let quality: Quality
    public let name: String
    public let unit: String
    /// Share of the quality's score, 0 to 1.
    public let weight: Decimal
    public let anchor: Anchor

    public var id: String { quality.rawValue + name }
}

public struct TradeOffFlag: Sendable, Hashable, Codable {
    /// For example: "Projection up, but contact 6 cm further ahead. Check over-projection."
    public let message: String
}

public enum PSRFormula {
    /// The version new runs are scored with.
    public static let version = FormulaVersion.current.rawValue

    // Anchors, section 8 of the brief. These five are the same in every
    // version so far.
    static let contactTime = Anchor(zeroAt: 180, hundredAt: 90)
    static let flightToContact = Anchor(zeroAt: tenths(4), hundredAt: tenths(12))
    static let verticalOscillation = Anchor(zeroAt: 8, hundredAt: 3)
    static let contactPosition = Anchor(zeroAt: 20, hundredAt: 0)
    static let stepFrequency = Anchor(zeroAt: 3, hundredAt: 5)

    /// Step length is scored against the split it was measured in, because
    /// the first steps out of a start are much shorter than the ones after.
    static func stepLength(for split: SprintSplit, version: FormulaVersion = .current) -> Anchor {
        switch (version, split) {
        case (.brief, _), (.draft1_1, .second10):
            return Anchor(zeroAt: 1, hundredAt: tenths(22))
        case (.draft1_1, .first10):
            return Anchor(zeroAt: 1, hundredAt: tenths(15))
        }
    }

    /// Speed is scored against the phase it was run in, because 0 to 10 m
    /// and 10 to 20 m speeds are not comparable directly.
    static func speed(for split: SprintSplit, version: FormulaVersion = .current) -> Anchor {
        switch (version, split) {
        case (.brief, .first10): return Anchor(zeroAt: 4, hundredAt: 7)
        case (.draft1_1, .first10): return Anchor(zeroAt: 4, hundredAt: 6)
        case (_, .second10): return Anchor(zeroAt: tenths(55), hundredAt: tenths(95))
        }
    }

    public static func score(
        _ inputs: SplitInputs,
        split: SprintSplit,
        version: FormulaVersion = .current
    ) -> SplitScores {
        let lengthAnchor = stepLength(for: split, version: version)
        let third = Decimal(1) / Decimal(3)
        let half = tenths(5)
        let quarter = Decimal(25) / Decimal(100)

        let contact = Part("Ground contact time", inputs.contactTimeMs, "ms", contactTime)
        let ratio = Part("Flight to contact ratio", inputs.flightToContact, "", flightToContact)
        let oscillation = Part("Vertical oscillation", inputs.verticalOscillationCm, "cm", verticalOscillation)
        let length = Part("Step length", inputs.stepLengthM, "m", lengthAnchor)
        let position = Part("Contact position", inputs.contactPositionCm, "cm ahead of hip", contactPosition)
        let frequency = Part("Step frequency", inputs.stepFrequency, "steps/s", stepFrequency)
        let pace = Part("Average speed", inputs.averageSpeed, "m/s", speed(for: split, version: version))

        // Reactivity: equal thirds. Summed first, then divided once, so the
        // repeating decimal of one third never enters the total.
        let reactivity = combine(.reactivity, [(contact, third), (ratio, third), (oscillation, third)], divisor: 3)
        // Projection: 60% step length, 40% contact position.
        let projection = combine(.projection, [(length, tenths(6)), (position, tenths(4))])
        // Switching: equal halves.
        let switching = combine(.switching, [(frequency, half), (ratio, half)])
        // Economy: half speed, a quarter each contact time and oscillation.
        let economy = combine(.economy, [(pace, half), (contact, quarter), (oscillation, quarter)])

        return SplitScores(
            split: split,
            formulaVersion: version.rawValue,
            economy: economy,
            projection: projection,
            switching: switching,
            reactivity: reactivity,
            strategy: strategy(
                stepLengthScore: roundHalfUp(lengthAnchor.score(of: inputs.stepLengthM)),
                stepFrequencyScore: roundHalfUp(stepFrequency.score(of: inputs.stepFrequency))
            )
        )
    }

    /// The formula as data, read back from the scoring code itself so the
    /// formula screen can never drift from what is actually computed.
    public static func rows(for split: SprintSplit, version: FormulaVersion = .current) -> [FormulaRow] {
        let blank = SplitInputs(
            contactTimeMs: 0,
            flightToContact: 0,
            verticalOscillationCm: 0,
            stepLengthM: 0,
            contactPositionCm: 0,
            stepFrequency: 0,
            averageSpeed: 0
        )
        var rows: [FormulaRow] = []
        for quality in score(blank, split: split, version: version).all {
            for part in quality.subScores {
                rows.append(FormulaRow(
                    quality: quality.quality,
                    name: part.name,
                    unit: part.unit,
                    weight: part.weight,
                    anchor: part.anchor
                ))
            }
        }
        return rows
    }

    /// Draft rule, not from the brief: compares the step length sub-score
    /// with the step frequency sub-score. A gap of more than `margin` points
    /// names the larger one. To be replaced by a rule based on the athlete's
    /// own history once there is real data.
    public static func strategy(stepLengthScore: Int, stepFrequencyScore: Int, margin: Int = 15) -> StepStrategy {
        if stepLengthScore - stepFrequencyScore > margin {
            return .lengthLed
        }
        if stepFrequencyScore - stepLengthScore > margin {
            return .rateLed
        }
        return .balanced
    }

    /// The over-projection flag from the brief. Raised when projection goes
    /// up from the previous split and something else gets worse: flight time
    /// falls, trunk rotation rises, or the foot lands further ahead of the
    /// hip. The flag names the metric. It never changes a score.
    public static func overProjectionFlag(
        previous: SplitInputs,
        previousScores: SplitScores,
        current: SplitInputs,
        currentScores: SplitScores
    ) -> TradeOffFlag? {
        guard currentScores.projection.score > previousScores.projection.score else {
            return nil
        }
        if current.contactPositionCm > previous.contactPositionCm {
            let change = current.contactPositionCm - previous.contactPositionCm
            return TradeOffFlag(
                message: "Projection up, but contact \(text(change)) cm further ahead. Check over-projection."
            )
        }
        if let before = previous.flightTimeMs, let after = current.flightTimeMs, after < before {
            return TradeOffFlag(
                message: "Projection up, but flight time down \(text(before - after)) ms. Check over-projection."
            )
        }
        if let before = previous.trunkRotationDeg, let after = current.trunkRotationDeg, after > before {
            return TradeOffFlag(
                message: "Projection up, but trunk rotation up \(text(after - before))°. Check over-projection."
            )
        }
        return nil
    }

    // MARK: - Arithmetic

    private struct Part {
        let name: String
        let value: Decimal
        let unit: String
        let anchor: Anchor

        init(_ name: String, _ value: Decimal, _ unit: String, _ anchor: Anchor) {
            self.name = name
            self.value = value
            self.unit = unit
            self.anchor = anchor
        }
    }

    /// Weighted mean of sub-scores, rounded to a whole number.
    ///
    /// When `divisor` is given, the weights are treated as equal and the
    /// sub-scores are summed and divided once.
    private static func combine(
        _ quality: Quality,
        _ parts: [(part: Part, weight: Decimal)],
        divisor: Decimal? = nil
    ) -> QualityScore {
        var total = Decimal(0)
        var subScores: [SubScore] = []
        for entry in parts {
            let fraction = entry.part.anchor.fraction(of: entry.part.value)
            let multiplier = divisor == nil ? entry.weight * 100 : Decimal(100)
            if fraction.denominator != 0 {
                // Multiply before dividing so exact results stay exact.
                total += (multiplier * fraction.numerator) / fraction.denominator
            }
            subScores.append(SubScore(
                name: entry.part.name,
                value: entry.part.value,
                unit: entry.part.unit,
                weight: entry.weight,
                anchor: entry.part.anchor,
                score: roundHalfUp(entry.part.anchor.score(of: entry.part.value))
            ))
        }
        if let divisor, divisor != 0 {
            total = total / divisor
        }
        return QualityScore(quality: quality, score: roundHalfUp(total), subScores: subScores)
    }

    /// Rounds to a whole number, halves up. The value is first rounded to
    /// nine decimal places so a result such as 53.4999999999 from a repeating
    /// decimal is treated as the 53.5 it stands for.
    static func roundHalfUp(_ value: Decimal) -> Int {
        let tidy = rounded(value, places: 9)
        let whole = rounded(tidy, places: 0)
        return NSDecimalNumber(decimal: whole).intValue
    }

    static func rounded(_ value: Decimal, places: Int) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, places, .plain)
        return output
    }

    /// A Decimal from a measured Double, rounded to a fixed number of places.
    /// Goes through an integer so no binary fraction leaks in.
    static func decimal(_ value: Double, places: Int) -> Decimal {
        guard value.isFinite else {
            return 0
        }
        var power = 1.0
        var divisor = Decimal(1)
        for _ in 0..<max(0, places) {
            power *= 10
            divisor *= 10
        }
        let scaled = (value * power).rounded(.toNearestOrAwayFromZero)
        return Decimal(Int(scaled)) / divisor
    }

    /// An exact Decimal with one decimal place: `tenths(12)` is 1.2.
    static func tenths(_ value: Int) -> Decimal {
        Decimal(value) / Decimal(10)
    }

    private static func text(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }
}
