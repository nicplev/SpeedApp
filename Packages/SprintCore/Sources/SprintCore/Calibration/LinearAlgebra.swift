import Foundation

/// Small dense linear algebra helpers. The systems here are tiny (3 to 8
/// unknowns), so plain Gaussian elimination is enough and keeps the package
/// free of platform frameworks.
enum LinearAlgebra {
    /// Solves `a · x = b`. Returns nil when `a` is singular.
    static func solve(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        let n = b.count
        guard n > 0, a.count == n, a.allSatisfy({ $0.count == n }) else {
            return nil
        }
        var m = a
        var rhs = b
        let scale = m.flatMap { $0 }.map { abs($0) }.max() ?? 0
        guard scale > 0 else {
            return nil
        }

        for col in 0..<n {
            // Partial pivoting: bring the largest remaining entry to the diagonal.
            var pivot = col
            var best = abs(m[col][col])
            var row = col + 1
            while row < n {
                if abs(m[row][col]) > best {
                    best = abs(m[row][col])
                    pivot = row
                }
                row += 1
            }
            guard best > 1e-13 * scale else {
                return nil
            }
            if pivot != col {
                m.swapAt(pivot, col)
                rhs.swapAt(pivot, col)
            }
            row = col + 1
            while row < n {
                let factor = m[row][col] / m[col][col]
                if factor != 0 {
                    for k in col..<n {
                        m[row][k] -= factor * m[col][k]
                    }
                    rhs[row] -= factor * rhs[col]
                }
                row += 1
            }
        }

        var x = [Double](repeating: 0, count: n)
        var row = n - 1
        while row >= 0 {
            var sum = rhs[row]
            var k = row + 1
            while k < n {
                sum -= m[row][k] * x[k]
                k += 1
            }
            x[row] = sum / m[row][row]
            row -= 1
        }
        return x
    }

    /// Least-squares solution of an over-determined system through the normal
    /// equations. Callers normalise their inputs first so this stays well
    /// conditioned.
    static func leastSquares(rows: [[Double]], values: [Double]) -> [Double]? {
        guard let width = rows.first?.count, width > 0, rows.count == values.count,
              rows.count >= width, rows.allSatisfy({ $0.count == width }) else {
            return nil
        }
        var ata = [[Double]](repeating: [Double](repeating: 0, count: width), count: width)
        var atb = [Double](repeating: 0, count: width)
        for (row, value) in zip(rows, values) {
            for i in 0..<width {
                atb[i] += row[i] * value
                for j in 0..<width {
                    ata[i][j] += row[i] * row[j]
                }
            }
        }
        return solve(ata, atb)
    }

    /// Product of two 3×3 matrices stored row by row.
    static func multiply3x3(_ a: [Double], _ b: [Double]) -> [Double] {
        var out = [Double](repeating: 0, count: 9)
        for r in 0..<3 {
            for c in 0..<3 {
                var sum = 0.0
                for k in 0..<3 {
                    sum += a[r * 3 + k] * b[k * 3 + c]
                }
                out[r * 3 + c] = sum
            }
        }
        return out
    }

    /// Inverse of a 3×3 matrix stored row by row. Returns nil when singular.
    static func invert3x3(_ m: [Double]) -> [Double]? {
        guard m.count == 9 else {
            return nil
        }
        let a = m[0], b = m[1], c = m[2]
        let d = m[3], e = m[4], f = m[5]
        let g = m[6], h = m[7], i = m[8]
        let det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
        let scale = m.map { abs($0) }.max() ?? 0
        guard scale > 0, abs(det) > 1e-13 * scale * scale * scale else {
            return nil
        }
        return [
            (e * i - f * h) / det, (c * h - b * i) / det, (b * f - c * e) / det,
            (f * g - d * i) / det, (a * i - c * g) / det, (c * d - a * f) / det,
            (d * h - e * g) / det, (b * g - a * h) / det, (a * e - b * d) / det
        ]
    }
}
