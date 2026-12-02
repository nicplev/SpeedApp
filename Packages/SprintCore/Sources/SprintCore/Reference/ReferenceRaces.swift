import Foundation

// Published race analyses, kept as data so the report can put a run beside
// them and so the formula's anchors can be checked against real sprinting.
//
// These are context, not targets. Every time here is measured from the gun,
// out of blocks, in spikes on a track. The app times from the first movement
// of the hip, so a split that starts at 0 m does not compare directly. A
// segment between two lines (10 to 20 m, say) does, because the start
// convention cancels out.

public enum ReferenceSex: String, Sendable, Codable, Hashable {
    case men
    case women
}

/// One 100 m race, with the time at every 10 m.
public struct ReferenceRace: Sendable, Hashable, Identifiable {
    public let athlete: String
    public let sex: ReferenceSex
    /// For example "Final" or "Semi-final".
    public let round: String
    /// The source's own description of the athlete's standing.
    public let level: String
    /// Seconds from the gun at 10, 20 ... 100 m. Ten values.
    public let splits: [Double]
    /// Seconds from the gun to first pressure on the blocks, as the source
    /// defines it. Nil where the scan of the source cannot be read reliably.
    public let reactionTime: Double?
    public let stepCount: Double
    /// Steps per second: the step count divided by the race time from the
    /// gun, so the reaction time is in it and the rate while running is a
    /// little higher.
    public let stepFrequency: Double
    /// Metres, averaged over the race.
    public let stepLength: Double
    /// True when the 10 m split does not fit the rest of the race. Anything
    /// that depends on it is left out of the report.
    public let tenMetreSplitDoubtful: Bool

    public var id: String { "\(athlete) \(round)" }

    /// The 100 m time.
    public var time: Double { splits.last ?? 0 }

    /// Seconds between two distances that are multiples of 10 m. Nil
    /// otherwise. `from` of 0 gives the time from the gun.
    public func segment(from: Int, to: Int) -> Double? {
        guard from % 10 == 0, to % 10 == 0, from >= 0, to > from, to <= splits.count * 10 else {
            return nil
        }
        let end = splits[to / 10 - 1]
        let start = from == 0 ? 0 : splits[from / 10 - 1]
        return end - start
    }

    /// The 10 to 20 m segment, which is the one the app's own 10 to 20 m
    /// split compares with.
    public var segment10to20: Double? { segment(from: 10, to: 20) }

    /// Average speed from 10 to 20 m, metres per second.
    public var speed10to20: Double? {
        segment10to20.flatMap { $0 > 0 ? 10 / $0 : nil }
    }

    /// The 10 m time with the reaction time taken off: from first pressure
    /// on the blocks, not from the gun. Still not the app's clock, which
    /// starts a little later, once the hip has moved.
    public var tenMetresFromFirstPressure: Double? {
        guard let reactionTime, let first = splits.first else {
            return nil
        }
        return first - reactionTime
    }

    /// The shortest 10 m segment after the first.
    public var fastestSegment: Double? {
        zip(splits.dropFirst(), splits).map { $0 - $1 }.min()
    }
}

public enum ReferenceData {
    /// Changes whenever a value below changes.
    public static let version = "rome-1987-v1"

    public static let event = "World Championships, Rome 1987"

    /// Shown wherever these figures appear.
    public static let citation = "Film analysis by the Biomechanics and Computing Department, FTVS Charles University, Prague, as printed in The Charlie Francis Training System, tables 1 to 3."

    /// Shown with any figure of Johnson's.
    public static let johnsonNote = "Johnson's 1987 marks were later annulled after he admitted steroid use."

    // Split times are primary. Where the source's printed segment time
    // disagrees with its own splits (Lewis 20 to 30 m, Hass 10 to 20 m), the
    // splits are used.
    public static let rome1987: [ReferenceRace] = [
        ReferenceRace(
            athlete: "Ben Johnson", sex: .men, round: "Final", level: "World champion",
            splits: [1.86, 2.87, 3.80, 4.66, 5.55, 6.38, 7.21, 8.11, 8.98, 9.83],
            // Printed too small to read in the scan.
            reactionTime: nil,
            stepCount: 46.2, stepFrequency: 4.70, stepLength: 2.16,
            tenMetreSplitDoubtful: false
        ),
        ReferenceRace(
            athlete: "Carl Lewis", sex: .men, round: "Final", level: "World number two",
            splits: [1.94, 2.97, 3.92, 4.77, 5.67, 6.50, 7.33, 8.23, 9.09, 9.93],
            reactionTime: 0.196,
            stepCount: 43.6, stepFrequency: 4.39, stepLength: 2.29,
            tenMetreSplitDoubtful: false
        ),
        ReferenceRace(
            athlete: "Ben Johnson", sex: .men, round: "Semi-final", level: "World champion",
            splits: [1.84, 2.88, 3.83, 4.73, 5.64, 6.51, 7.38, 8.26, 9.15, 10.15],
            reactionTime: 0.127,
            stepCount: 45.5, stepFrequency: 4.48, stepLength: 2.20,
            tenMetreSplitDoubtful: false
        ),
        ReferenceRace(
            // Printed as "Hass" in the source.
            athlete: "Christian Haas", sex: .men, round: "Semi-final", level: "World top 20",
            splits: [1.99, 3.07, 4.09, 5.01, 5.94, 6.88, 7.81, 8.75, 9.70, 10.65],
            reactionTime: 0.176,
            stepCount: 45, stepFrequency: 4.23, stepLength: 2.22,
            tenMetreSplitDoubtful: false
        ),
        ReferenceRace(
            athlete: "Angella Issajenko", sex: .women, round: "Semi-final", level: "World top 5",
            splits: [2.07, 3.14, 4.18, 5.13, 6.10, 7.05, 8.02, 8.99, 9.97, 10.99],
            reactionTime: 0.222,
            stepCount: 49.2, stepFrequency: 4.48, stepLength: 2.03,
            tenMetreSplitDoubtful: false
        ),
        ReferenceRace(
            athlete: "Angela Phipps", sex: .women, round: "Semi-final", level: "World top 20",
            // 2.08 s at 10 m puts her level with Issajenko, then 0.19 s
            // slower over the next 10 m. The 20 m time fits the rest of
            // her race, so the 10 m time is the likely misprint.
            splits: [2.08, 3.34, 4.46, 5.47, 6.48, 7.53, 8.56, 9.60, 10.62, 11.67],
            reactionTime: 0.230,
            stepCount: 50, stepFrequency: 4.28, stepLength: 2.00,
            tenMetreSplitDoubtful: true
        )
    ]

    /// The races whose 10 to 20 m segment can be trusted, fastest first.
    public static var segment10to20Ladder: [ReferenceRace] {
        rome1987
            .filter { !$0.tenMetreSplitDoubtful && $0.segment10to20 != nil }
            .sorted { ($0.segment10to20 ?? 0) < ($1.segment10to20 ?? 0) }
    }

    /// The highest average speed from 10 to 20 m in the data, metres per
    /// second.
    public static var fastestSpeed10to20: Double? {
        segment10to20Ladder.first?.speed10to20
    }

    /// The highest average speed over the first 10 m, measured from first
    /// pressure on the blocks, metres per second.
    public static var fastestSpeed0to10FromFirstPressure: Double? {
        rome1987
            .filter { !$0.tenMetreSplitDoubtful }
            .compactMap { $0.tenMetresFromFirstPressure }
            .min()
            .map { 10 / $0 }
    }
}
