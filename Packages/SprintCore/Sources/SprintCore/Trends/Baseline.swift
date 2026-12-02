import Foundation

/// Change in one metric from an athlete's baseline run.
public struct BaselineChange: Sendable, Hashable {
    public enum Reading: Sendable, Hashable {
        /// The change is bigger than the app's measured run-to-run noise.
        case realChange
        /// The change is inside the noise: treat the two runs as the same.
        case withinNoise
        /// The noise for this metric has not been measured yet, so the app
        /// cannot say whether the change is real.
        case noiseNotMeasured
    }

    public let baseline: Double
    public let value: Double
    public let difference: Double
    /// Percentage change from baseline. Nil when the baseline is zero.
    public let percent: Double?
    public let reading: Reading

    /// - Parameter smallestRealChange: the smallest difference between two
    ///   runs that is more than measurement noise, in the metric's own units.
    ///   It comes from the Phase 6 validation. Pass nil until it has been
    ///   measured; the app then shows the change without calling it real.
    public init(baseline: Double, value: Double, smallestRealChange: Double?) {
        self.baseline = baseline
        self.value = value
        difference = value - baseline
        percent = baseline != 0 ? 100 * (value - baseline) / abs(baseline) : nil
        if let threshold = smallestRealChange {
            reading = abs(value - baseline) >= threshold ? .realChange : .withinNoise
        } else {
            reading = .noiseNotMeasured
        }
    }
}

/// The app's measured accuracy, shown on the in-app accuracy page. Every
/// value is nil until the Phase 6 field validation has produced it. Nothing
/// here is filled in from another product's figures.
public struct MeasuredAccuracy: Sendable, Hashable, Codable {
    public struct Entry: Sendable, Hashable, Codable, Identifiable {
        public let metric: String
        public let reference: String
        public let sampleSize: Int?
        /// Mean difference from the reference, in the metric's units.
        public let bias: Double?
        public let typicalError: Double?
        public let smallestRealChange: Double?
        public let unit: String

        public var id: String { metric }
        public var isMeasured: Bool { sampleSize != nil }
    }

    public let entries: [Entry]

    /// The list the accuracy page shows before any validation has been run.
    public static let notYetMeasured = MeasuredAccuracy(entries: [
        Entry(metric: "20 m time", reference: "Timing gates", sampleSize: nil,
              bias: nil, typicalError: nil, smallestRealChange: nil, unit: "s"),
        Entry(metric: "10 m split", reference: "Timing gates", sampleSize: nil,
              bias: nil, typicalError: nil, smallestRealChange: nil, unit: "s"),
        Entry(metric: "Step length", reference: "Tape-measured marks", sampleSize: nil,
              bias: nil, typicalError: nil, smallestRealChange: nil, unit: "m"),
        Entry(metric: "Contact time", reference: "Hand-labelled frames", sampleSize: nil,
              bias: nil, typicalError: nil, smallestRealChange: nil, unit: "s")
    ])
}
