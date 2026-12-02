import Foundation

/// A plane-to-plane projective mapping, stored as a 3×3 matrix row by row.
public struct Homography: Sendable, Hashable, Codable {
    public let elements: [Double]

    public init?(elements: [Double]) {
        guard elements.count == 9 else {
            return nil
        }
        self.elements = elements
    }

    public func apply(_ p: Point2D) -> Point2D? {
        let m = elements
        let w = m[6] * p.x + m[7] * p.y + m[8]
        guard abs(w) > 1e-12 else {
            return nil
        }
        return Point2D(
            x: (m[0] * p.x + m[1] * p.y + m[2]) / w,
            y: (m[3] * p.x + m[4] * p.y + m[5]) / w
        )
    }

    public func inverted() -> Homography? {
        guard let inverse = LinearAlgebra.invert3x3(elements) else {
            return nil
        }
        return Homography(elements: inverse)
    }

    /// Fits the mapping that takes each `source` point to its `target` point,
    /// by least squares. Needs at least four pairs, not all on one line.
    ///
    /// Both point sets are shifted and scaled first (Hartley normalisation) so
    /// the fit stays stable when one set is in metres and the other in
    /// thousands of pixels.
    public static func fit(from source: [Point2D], to target: [Point2D]) -> Homography? {
        guard source.count == target.count, source.count >= 4 else {
            return nil
        }
        guard let ns = Normalisation(points: source), let nt = Normalisation(points: target) else {
            return nil
        }
        var rows: [[Double]] = []
        var values: [Double] = []
        for (s, t) in zip(source, target) {
            let a = ns.apply(s)
            let b = nt.apply(t)
            rows.append([a.x, a.y, 1, 0, 0, 0, -b.x * a.x, -b.x * a.y])
            values.append(b.x)
            rows.append([0, 0, 0, a.x, a.y, 1, -b.y * a.x, -b.y * a.y])
            values.append(b.y)
        }
        guard let h = LinearAlgebra.leastSquares(rows: rows, values: values) else {
            return nil
        }
        let normalised = [h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7], 1.0]
        // Undo the normalisation: H = Tt⁻¹ · Ĥ · Ts.
        let combined = LinearAlgebra.multiply3x3(
            nt.inverseMatrix,
            LinearAlgebra.multiply3x3(normalised, ns.matrix)
        )
        guard abs(combined[8]) > 1e-12 else {
            return Homography(elements: combined)
        }
        return Homography(elements: combined.map { $0 / combined[8] })
    }

    /// Shift to the centroid, then scale so the mean distance from it is √2.
    private struct Normalisation {
        let cx: Double
        let cy: Double
        let scale: Double

        init?(points: [Point2D]) {
            let n = Double(points.count)
            guard n > 0 else {
                return nil
            }
            let cx = points.reduce(0) { $0 + $1.x } / n
            let cy = points.reduce(0) { $0 + $1.y } / n
            let meanDistance = points.reduce(0) { sum, p in
                sum + ((p.x - cx) * (p.x - cx) + (p.y - cy) * (p.y - cy)).squareRoot()
            } / n
            guard meanDistance > 1e-12 else {
                return nil
            }
            self.cx = cx
            self.cy = cy
            self.scale = 2.0.squareRoot() / meanDistance
        }

        func apply(_ p: Point2D) -> Point2D {
            Point2D(x: (p.x - cx) * scale, y: (p.y - cy) * scale)
        }

        var matrix: [Double] {
            [scale, 0, -scale * cx, 0, scale, -scale * cy, 0, 0, 1]
        }

        var inverseMatrix: [Double] {
            [1 / scale, 0, cx, 0, 1 / scale, cy, 0, 0, 1]
        }
    }
}
