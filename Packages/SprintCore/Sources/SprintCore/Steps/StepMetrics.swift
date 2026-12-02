import Foundation

public enum Leg: String, Sendable, Codable, Hashable {
    case left
    case right
}

/// The written rule for when a foot is on the ground. It is versioned with
/// the analysis and printed under contact time on the report, because the
/// rule decides the number: against a force plate, video tends to read
/// contact a little long and flight a little short.
public struct ContactDefinition: Sendable, Hashable, Codable {
    public let version: String
    public let touchdown: String
    public let toeOff: String

    public static let current = ContactDefinition(
        version: "stance-1.0-draft",
        touchdown: "Touchdown is the first frame the foot is on the ground and has stopped moving.",
        toeOff: "Toe-off is the last frame before the foot leaves the ground."
    )
}

/// One ground contact, as found by the contact detector or corrected by the
/// coach.
public struct StepEvent: Sendable, Hashable, Codable {
    public var leg: Leg
    /// Seconds on the clip's clock.
    public var touchdownTime: Double
    public var toeOffTime: Double
    /// Where the foot lands, in metres down the lane.
    public var footAlong: Double
    /// Where the hip is at touchdown, in metres down the lane.
    public var hipAlongAtTouchdown: Double
    /// 0 to 1.
    public var confidence: Double
    /// True when the coach has moved an event by hand.
    public var edited: Bool

    public init(
        leg: Leg,
        touchdownTime: Double,
        toeOffTime: Double,
        footAlong: Double,
        hipAlongAtTouchdown: Double,
        confidence: Double = 1,
        edited: Bool = false
    ) {
        self.leg = leg
        self.touchdownTime = touchdownTime
        self.toeOffTime = toeOffTime
        self.footAlong = footAlong
        self.hipAlongAtTouchdown = hipAlongAtTouchdown
        self.confidence = confidence
        self.edited = edited
    }
}

/// The numbers for one step, as defined in the brief (section 6.2).
public struct StepMetrics: Sendable, Hashable, Codable, Identifiable {
    /// 1 for the first ground contact after the start.
    public let number: Int
    public let leg: Leg
    /// Toe-off minus touchdown, in seconds.
    public let contactTime: Double
    /// Next touchdown minus this toe-off, in seconds. Nil for the last step.
    public let flightTime: Double?
    /// Distance from this contact to the next, in metres. Nil for the last step.
    public let stepLength: Double?
    /// Foot position at touchdown minus hip position, in metres. Positive
    /// means the foot lands ahead of the hip.
    public let contactPosition: Double
    public let footAlong: Double
    public let confidence: Double
    public let edited: Bool
    /// Step length divided by leg length. Nil without a leg length.
    public let relativeStepLength: Double?

    public var id: Int { number }

    /// Contact plus flight, in seconds.
    public var stepTime: Double? {
        flightTime.map { contactTime + $0 }
    }

    /// Steps per second.
    public var frequency: Double? {
        stepTime.flatMap { $0 > 0 ? 1 / $0 : nil }
    }

    /// Step length divided by step time, which equals step length times
    /// step frequency. Metres per second.
    public var velocity: Double? {
        guard let stepLength, let stepTime, stepTime > 0 else {
            return nil
        }
        return stepLength / stepTime
    }

    public var flightToContact: Double? {
        guard let flightTime, contactTime > 0 else {
            return nil
        }
        return flightTime / contactTime
    }
}

public enum StepTable {
    /// Builds the per-step table from contacts in the order they happened.
    public static func metrics(from events: [StepEvent], legLength: Double? = nil) -> [StepMetrics] {
        let ordered = events.sorted { $0.touchdownTime < $1.touchdownTime }
        var rows: [StepMetrics] = []
        for (index, event) in ordered.enumerated() {
            let next = index + 1 < ordered.count ? ordered[index + 1] : nil
            let stepLength = next.map { $0.footAlong - event.footAlong }
            var relative: Double?
            if let stepLength, let legLength, legLength > 0 {
                relative = stepLength / legLength
            }
            rows.append(StepMetrics(
                number: index + 1,
                leg: event.leg,
                contactTime: event.toeOffTime - event.touchdownTime,
                flightTime: next.map { $0.touchdownTime - event.toeOffTime },
                stepLength: stepLength,
                contactPosition: event.footAlong - event.hipAlongAtTouchdown,
                footAlong: event.footAlong,
                confidence: event.confidence,
                edited: event.edited,
                relativeStepLength: relative
            ))
        }
        return rows
    }

    /// Checks the contacts make sense before any metric is reported: legs
    /// alternate, and contact and flight times fall in a plausible range.
    /// Returns the step numbers that fail.
    public static func implausibleSteps(
        in steps: [StepMetrics],
        contactRange: ClosedRange<Double> = 0.06...0.35,
        flightRange: ClosedRange<Double> = 0.0...0.25
    ) -> [Int] {
        var failed: [Int] = []
        for (index, step) in steps.enumerated() {
            var ok = contactRange.contains(step.contactTime)
            if let flight = step.flightTime, !flightRange.contains(flight) {
                ok = false
            }
            if index > 0, steps[index - 1].leg == step.leg {
                ok = false
            }
            if !ok {
                failed.append(step.number)
            }
        }
        return failed
    }
}

/// Averages over the steps in one split.
public struct StepAverages: Sendable, Hashable, Codable {
    public let stepCount: Int
    public let contactTime: Double?
    public let flightTime: Double?
    public let stepLength: Double?
    public let frequency: Double?
    public let velocity: Double?
    public let contactPosition: Double?
    public let flightToContact: Double?
    public let relativeStepLength: Double?
    /// Left and right contact time difference as a percentage of their mean.
    /// Nil unless both legs have at least one step.
    public let contactTimeAsymmetry: Double?

    /// - Parameters:
    ///   - range: the stretch of lane, in metres. A step belongs to the split
    ///     its foot lands in.
    ///   - excludingFirstStep: leaves step 1 out of the averages. The first
    ///     step out of a standing or crouch start is unlike the rest.
    public init(steps: [StepMetrics], in range: Range<Double>, excludingFirstStep: Bool = false) {
        let selected = steps.filter { step in
            range.contains(step.footAlong) && !(excludingFirstStep && step.number == 1)
        }
        stepCount = selected.count
        contactTime = Statistics.mean(selected.map { $0.contactTime })
        flightTime = Statistics.mean(selected.compactMap { $0.flightTime })
        stepLength = Statistics.mean(selected.compactMap { $0.stepLength })
        frequency = Statistics.mean(selected.compactMap { $0.frequency })
        velocity = Statistics.mean(selected.compactMap { $0.velocity })
        contactPosition = Statistics.mean(selected.map { $0.contactPosition })
        flightToContact = Statistics.mean(selected.compactMap { $0.flightToContact })
        relativeStepLength = Statistics.mean(selected.compactMap { $0.relativeStepLength })

        let left = Statistics.mean(selected.filter { $0.leg == .left }.map { $0.contactTime })
        let right = Statistics.mean(selected.filter { $0.leg == .right }.map { $0.contactTime })
        if let left, let right, left + right > 0 {
            contactTimeAsymmetry = 100 * abs(left - right) / ((left + right) / 2)
        } else {
            contactTimeAsymmetry = nil
        }
    }
}
