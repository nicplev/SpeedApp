import Foundation

/// Which lane line a calibration marker sits on. The near line is the one
/// closer to the camera.
public enum LaneLine: String, Sendable, Codable, Hashable, CaseIterable {
    case near
    case far
}

/// One marker the coach tapped: where it is on the track and where it is in
/// the frame. The tap point is the base of the marker, where it meets the
/// ground.
public struct CalibrationMark: Sendable, Hashable, Codable, Identifiable {
    public var line: LaneLine
    /// Metres down the lane from the start line.
    public var distance: Double
    public var pixel: Point2D

    public var id: String { "\(line.rawValue)-\(distance)" }

    public init(line: LaneLine, distance: Double, pixel: Point2D) {
        self.line = line
        self.distance = distance
        self.pixel = pixel
    }
}

public enum CalibrationKind: String, Sendable, Codable, Hashable {
    /// No usable calibration: times only, distances approximate.
    case none
    /// One row of markers. Correct only for an athlete on the marker line.
    case singleLine
    /// Markers on both lane lines. Maps the ground between the lines.
    case ground
}

public enum CalibrationError: Error, Equatable, Sendable {
    /// Fewer markers than the fit needs.
    case tooFewMarks(needed: Int, got: Int)
    /// The markers do not define a usable mapping, for example two taps on
    /// the same spot.
    case degenerate
}

/// Standard layouts, so capture screens and tests agree on what to ask for.
public enum CalibrationLayout {
    /// Lane width on a standard track, in metres.
    public static let trackLaneWidth = 1.22
    /// Suggested lane width when measuring out on grass, in metres.
    public static let grassLaneWidth = 1.2

    public static let nearDistances: [Double] = [0, 5, 10, 15, 20]
    /// The minimum far-line row. More far markers improve the fit.
    public static let farDistances: [Double] = [0, 10, 20]
}
