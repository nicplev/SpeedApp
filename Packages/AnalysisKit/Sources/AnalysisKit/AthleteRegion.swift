import CoreGraphics
import Foundation
import SprintCore

/// Where in the frame to look for the athlete.
///
/// A pose model shrinks whatever it is given to a small fixed size. Shown the
/// whole 24 m frame, an athlete is a few dozen pixels tall by the time the
/// model sees them. So the model is always given a crop: around the start
/// while the athlete has not been found, then around the athlete.
public enum AthleteRegion {
    /// The part of the frame an athlete setting up at the start occupies:
    /// from 2.5 m behind the line to 1.5 m past it, and from just below the
    /// ground to 2.3 m above it. Nil if the calibration cannot place it.
    public static func startZone(calibration: LaneCalibration, imageWidth: Int, imageHeight: Int) -> CGRect? {
        guard let behind = calibration.groundPixel(along: -2.5),
              let ahead = calibration.groundPixel(along: 1.5),
              let line = calibration.groundPixel(along: 0),
              let scale = calibration.pixelsPerMetre(atPixelX: line.x), scale > 0 else {
            return nil
        }
        let ground = max(behind.y, ahead.y, line.y)
        let region = CGRect(
            x: min(behind.x, ahead.x),
            y: ground - 2.3 * scale,
            width: abs(ahead.x - behind.x),
            height: 2.6 * scale
        ).intersection(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
        return region.isNull || region.width < 8 || region.height < 8 ? nil : region
    }

    /// A crop around a hip position, `halfSize` metres each way, clipped to
    /// the frame. Nil if nothing of it is inside the frame.
    public static func around(
        centreX: Double,
        centreY: Double,
        halfSize: Double,
        pixelsPerMetre scale: Double,
        imageWidth: Int,
        imageHeight: Int
    ) -> CGRect? {
        let half = halfSize * scale
        let region = CGRect(x: centreX - half, y: centreY - half, width: 2 * half, height: 2 * half)
            .intersection(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
        return region.isNull || region.isEmpty ? nil : region
    }
}
