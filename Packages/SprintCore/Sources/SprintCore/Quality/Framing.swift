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
