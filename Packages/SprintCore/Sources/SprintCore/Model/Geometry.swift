import Foundation

/// A point in the video frame, in pixels. Origin is the top-left corner and
/// y grows downwards, matching the pixel buffer.
public struct Point2D: Sendable, Hashable, Codable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A point on the ground, in metres.
/// `along` runs down the lane from the 0 m mark.
/// `across` runs from the near lane line (0) towards the far lane line.
public struct GroundPoint: Sendable, Hashable, Codable {
    public var along: Double
    public var across: Double

    public init(along: Double, across: Double) {
        self.along = along
        self.across = across
    }
}

enum Statistics {
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 1 {
            return sorted[mid]
        }
        return (sorted[mid - 1] + sorted[mid]) / 2
    }

    /// Median absolute deviation, scaled so it estimates a standard deviation
    /// for normally distributed noise.
    static func scaledMAD(_ values: [Double], around centre: Double) -> Double {
        let deviations = values.map { abs($0 - centre) }
        return 1.4826 * (median(deviations) ?? 0)
    }

    static func mean(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}
