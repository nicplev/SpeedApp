import Foundation

/// Where the tripod has to stand. Worked out from the lens's field of view,
/// which the camera reports for each format, never from the phone model.
public enum Framing {
    /// Track the frame has to hold: the 20 m plus run-off at each end.
    public static let defaultSpan = 24.0

    /// How far back from the running line the camera has to be for `span`
    /// metres of track to fill the frame, with the camera centred on the
    /// middle of the span. Nil for a field of view that makes no sense.
    public static func distanceNeeded(horizontalFieldOfViewDegrees fieldOfView: Double, span: Double = defaultSpan) -> Double? {
        guard fieldOfView > 1, fieldOfView < 179, span > 0 else {
            return nil
        }
        let half = fieldOfView / 2 * Double.pi / 180
        return span / 2 / tan(half)
    }

    /// Metres of track across the frame at a given distance back.
    public static func spanCovered(horizontalFieldOfViewDegrees fieldOfView: Double, distance: Double) -> Double? {
        guard fieldOfView > 1, fieldOfView < 179, distance > 0 else {
            return nil
        }
        let half = fieldOfView / 2 * Double.pi / 180
        return 2 * distance * tan(half)
    }

    /// Image scale at the running line when `span` metres fill the frame.
    public static func pixelsPerMetre(imageWidth: Int, span: Double = defaultSpan) -> Double {
        guard span > 0 else {
            return 0
        }
        return Double(imageWidth) / span
    }

    /// How long a 26 cm foot is in the frame, in pixels. The ankle and foot
    /// metrics need about 35.
    public static func footLengthPixels(imageWidth: Int, span: Double = defaultSpan, footLength: Double = 0.26) -> Double {
        pixelsPerMetre(imageWidth: imageWidth, span: span) * footLength
    }
}

/// Whether the calibrated lane sits well in the frame: enough track before
/// the start and after the finish, and not so much that pixels are wasted.
///
/// The limits are draft values to settle on Phase 0 clips.
public struct FramingCheck: Sendable, Hashable {
    public enum Issue: Sendable, Hashable {
        /// Less track than needed in view before the 0 m mark.
        case startNearEdge(visible: Double)
        /// Less track than needed in view beyond the 20 m mark.
        case finishNearEdge(visible: Double)
        /// So much track in view that the athlete is needlessly small.
        case tooFarBack(span: Double)

        /// Sentence-case text for the capture screen.
        public var message: String {
            switch self {
            case .startNearEdge(let visible):
                return String(format: "Only %.1f m of track is in view before the start. Move back or turn towards the start.", max(0, visible))
            case .finishNearEdge(let visible):
                return String(format: "Only %.1f m of track is in view past the finish. Move back or turn towards the finish.", max(0, visible))
            case .tooFarBack(let span):
                return String(format: "%.0f m of track is in view. Moving closer would make the athlete larger.", span)
            }
        }
    }

    /// Track needed in view before the 0 m mark: room for the set position,
    /// where the hip is behind the line, with the trailing leg behind that.
    public static let neededBeforeStart = 1.5
    /// Track needed in view past the 20 m mark, so the hip is still being
    /// followed as it crosses the line.
    public static let neededAfterFinish = 1.0
    /// More track than this in view means the tripod is further back than
    /// it needs to be.
    public static let wastefulSpan = 30.0

    /// Metres of track in view before the 0 m mark. Negative if the mark is
    /// out of frame.
    public let beforeStart: Double
    /// Metres of track in view past the 20 m mark.
    public let afterFinish: Double
    /// Metres of track across the whole frame.
    public let span: Double
    /// True when the athlete runs right to left in the picture.
    public let runsRightToLeft: Bool
    public let issues: [Issue]

    public var isGood: Bool {
        issues.isEmpty
    }

    /// Nil when the calibration cannot be read at the frame edges.
    public init?(calibration: LaneCalibration, imageWidth: Int, finishDistance: Double = 20) {
        guard imageWidth > 0,
              let left = calibration.along(atPixelX: 0),
              let right = calibration.along(atPixelX: Double(imageWidth)),
              left.isFinite, right.isFinite, left != right else {
            return nil
        }
        runsRightToLeft = left > right
        let lowest = min(left, right)
        let highest = max(left, right)
        beforeStart = -lowest
        afterFinish = highest - finishDistance
        span = highest - lowest

        var found: [Issue] = []
        if beforeStart < Self.neededBeforeStart {
            found.append(.startNearEdge(visible: beforeStart))
        }
        if afterFinish < Self.neededAfterFinish {
            found.append(.finishNearEdge(visible: afterFinish))
        }
        if span > Self.wastefulSpan {
            found.append(.tooFarBack(span: span))
        }
        issues = found
    }
}
