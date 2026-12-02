import Foundation

/// Calibration from markers on both lane lines.
///
/// The markers give known ground positions (metres down the lane, and 0 or
/// one lane width across). A homography fitted through them maps any ground
/// point to the frame and back, so a foot on the ground is measured correctly
/// wherever the athlete runs between the lines.
///
/// Body points above the ground (the hip) use one extra assumption: a point
/// sits directly above its ground position in the frame. That holds when the
/// phone is level, which the capture screen checks with Core Motion.
public struct GroundCalibration: Sendable, Hashable, Codable {
    /// Ground (along, across) in metres to frame pixels.
    public let groundToImage: Homography
    /// Frame pixels to ground metres. Only meaningful for points on the ground.
    public let imageToGround: Homography
    public let laneWidth: Double
    /// Distance in metres between each marker's known ground position and
    /// where the fit puts it, in the order the markers were given.
    public let residuals: [Double]
    public let markCount: Int

    public static func fit(marks: [CalibrationMark], laneWidth: Double) throws -> GroundCalibration {
        let near = marks.filter { $0.line == .near }
        let far = marks.filter { $0.line == .far }
        guard marks.count >= 4 else {
            throw CalibrationError.tooFewMarks(needed: 4, got: marks.count)
        }
        guard near.count >= 2, far.count >= 2, laneWidth > 0 else {
            throw CalibrationError.degenerate
        }
        let ground = marks.map { mark in
            Point2D(x: mark.distance, y: mark.line == .near ? 0 : laneWidth)
        }
        let image = marks.map { $0.pixel }
        guard let forward = Homography.fit(from: ground, to: image),
              let backward = forward.inverted() else {
            throw CalibrationError.degenerate
        }

        var residuals: [Double] = []
        for (known, pixel) in zip(ground, image) {
            guard let mapped = backward.apply(pixel) else {
                throw CalibrationError.degenerate
            }
            let dx = mapped.x - known.x
            let dy = mapped.y - known.y
            residuals.append((dx * dx + dy * dy).squareRoot())
        }
        return GroundCalibration(
            groundToImage: forward,
            imageToGround: backward,
            laneWidth: laneWidth,
            residuals: residuals,
            markCount: marks.count
        )
    }

    /// Ground position of a point that is on the ground, such as a planted foot.
    public func groundPoint(atPixel pixel: Point2D) -> GroundPoint? {
        guard let p = imageToGround.apply(pixel) else {
            return nil
        }
        return GroundPoint(along: p.x, across: p.y)
    }

    public func pixel(at ground: GroundPoint) -> Point2D? {
        groundToImage.apply(Point2D(x: ground.along, y: ground.across))
    }

    /// Metres down the lane for a body point at horizontal pixel position
    /// `pixelX`, for an athlete `across` metres from the near lane line.
    ///
    /// Solves for the ground point at that lateral position whose image has
    /// the same horizontal pixel position.
    public func along(atPixelX pixelX: Double, across: Double) -> Double? {
        let g = groundToImage.elements
        let denominator = g[0] - pixelX * g[6]
        guard abs(denominator) > 1e-12 else {
            return nil
        }
        return (pixelX * (g[7] * across + g[8]) - g[1] * across - g[2]) / denominator
    }

    /// Local image scale along the lane at a ground position.
    public func pixelsPerMetre(along: Double, across: Double) -> Double? {
        let g = groundToImage.elements
        let w = g[6] * along + g[7] * across + g[8]
        guard abs(w) > 1e-12 else {
            return nil
        }
        let u = g[0] * along + g[1] * across + g[2]
        // d(u/w)/d(along)
        let derivative = (g[0] * w - u * g[6]) / (w * w)
        guard abs(derivative) > 1e-12 else {
            return nil
        }
        return abs(derivative)
    }

    /// Height above the ground, in metres, of a body point in the frame.
    /// Assumes square pixels and a level phone.
    public func height(ofPixel pixel: Point2D, across: Double) -> Double? {
        guard let distance = self.along(atPixelX: pixel.x, across: across),
              let ground = self.pixel(at: GroundPoint(along: distance, across: across)),
              let scale = pixelsPerMetre(along: distance, across: across) else {
            return nil
        }
        return (ground.y - pixel.y) / scale
    }
}
