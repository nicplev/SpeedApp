import Foundation

/// Calibration from one row of markers.
///
/// A quadratic curve maps the horizontal pixel position to metres down the
/// lane. Three markers define the curve; any extra markers check it and show
/// up in `residuals`. The curve also absorbs most lens distortion along the
/// marker line.
///
/// Limit: this is only correct for points directly above the marker line. An
/// athlete running to one side of it is mis-measured (parallax). Use
/// `GroundCalibration` when there are markers on both lane lines.
public struct LineCalibration: Sendable, Hashable, Codable {
    /// metres = c0 + c1·s + c2·s², where s = (pixelX − centre) / scale.
    public let coefficients: [Double]
    public let centre: Double
    public let scale: Double
    /// Ground line in the frame: pixelY = g0 + g1·s.
    public let groundLine: [Double]
    /// Fit error at each marker, in metres, in the order the markers were given.
    public let residuals: [Double]
    public let markCount: Int

    public static func fit(marks: [CalibrationMark]) throws -> LineCalibration {
        guard marks.count >= 3 else {
            throw CalibrationError.tooFewMarks(needed: 3, got: marks.count)
        }
        let xs = marks.map { $0.pixel.x }
        let centre = xs.reduce(0, +) / Double(xs.count)
        let scale = xs.map { abs($0 - centre) }.max() ?? 0
        guard scale > 1e-9 else {
            throw CalibrationError.degenerate
        }
        let s = xs.map { ($0 - centre) / scale }

        guard let c = LinearAlgebra.leastSquares(
            rows: s.map { [1, $0, $0 * $0] },
            values: marks.map { $0.distance }
        ) else {
            throw CalibrationError.degenerate
        }
        guard let g = LinearAlgebra.leastSquares(
            rows: s.map { [1, $0] },
            values: marks.map { $0.pixel.y }
        ) else {
            throw CalibrationError.degenerate
        }

        var residuals: [Double] = []
        for (value, mark) in zip(s, marks) {
            let fitted = c[0] + c[1] * value + c[2] * value * value
            residuals.append(fitted - mark.distance)
        }
        let result = LineCalibration(
            coefficients: c,
            centre: centre,
            scale: scale,
            groundLine: g,
            residuals: residuals,
            markCount: marks.count
        )
        // The curve must run one way across the markers. If it folds back,
        // two taps are probably swapped.
        let slopes = s.map { result.slope(atNormalised: $0) }
        guard slopes.allSatisfy({ $0 > 0 }) || slopes.allSatisfy({ $0 < 0 }) else {
            throw CalibrationError.degenerate
        }
        return result
    }

    private func normalised(_ pixelX: Double) -> Double {
        (pixelX - centre) / scale
    }

    private func slope(atNormalised s: Double) -> Double {
        coefficients[1] + 2 * coefficients[2] * s
    }

    /// Metres down the lane for a point directly above the marker line.
    public func metres(atPixelX pixelX: Double) -> Double {
        let s = normalised(pixelX)
        return coefficients[0] + coefficients[1] * s + coefficients[2] * s * s
    }

    /// Local image scale along the lane.
    public func pixelsPerMetre(atPixelX pixelX: Double) -> Double? {
        let metresPerPixel = abs(slope(atNormalised: normalised(pixelX))) / scale
        guard metresPerPixel > 1e-12 else {
            return nil
        }
        return 1 / metresPerPixel
    }

    /// Where the ground is in the frame, below a given horizontal position.
    public func groundPixelY(atPixelX pixelX: Double) -> Double {
        groundLine[0] + groundLine[1] * normalised(pixelX)
    }

    /// The horizontal pixel position of a distance down the lane. Used to
    /// draw the split lines over the video.
    public func pixelX(atMetres metres: Double) -> Double? {
        let a = coefficients[2]
        let b = coefficients[1]
        let c = coefficients[0] - metres
        if abs(a) < 1e-12 {
            guard abs(b) > 1e-12 else {
                return nil
            }
            return centre + scale * (-c / b)
        }
        let discriminant = b * b - 4 * a * c
        guard discriminant >= 0 else {
            return nil
        }
        let root = discriminant.squareRoot()
        let candidates = [(-b + root) / (2 * a), (-b - root) / (2 * a)]
        // The markers sit in −1...1; pick the root closest to that range.
        guard let best = candidates.min(by: { abs($0) < abs($1) }) else {
            return nil
        }
        return centre + scale * best
    }
}
