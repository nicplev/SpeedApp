import Foundation

/// Outlier rejection. A sample that sits far from the median of its
/// neighbours is replaced by that median.
public enum HampelFilter {
    public struct Output: Sendable, Hashable {
        public let values: [Double]
        /// Indices of the samples that were replaced.
        public let replaced: [Int]
    }

    /// - Parameters:
    ///   - halfWindow: samples each side of the one being checked.
    ///   - sigmas: how many robust standard deviations count as an outlier.
    public static func apply(_ values: [Double], halfWindow: Int = 3, sigmas: Double = 3) -> Output {
        guard values.count > 2, halfWindow > 0 else {
            return Output(values: values, replaced: [])
        }
        var out = values
        var replaced: [Int] = []
        for i in values.indices {
            let lower = max(0, i - halfWindow)
            let upper = min(values.count - 1, i + halfWindow)
            let window = Array(values[lower...upper])
            guard let median = Statistics.median(window) else {
                continue
            }
            let spread = Statistics.scaledMAD(window, around: median)
            guard spread > 0 else {
                continue
            }
            if abs(values[i] - median) > sigmas * spread {
                out[i] = median
                replaced.append(i)
            }
        }
        return Output(values: out, replaced: replaced)
    }
}

/// Zero-lag low-pass filter: a second-order Butterworth run forwards and then
/// backwards, so events are not shifted in time.
///
/// The cutoff is corrected for the two passes (Winter's 0.802 factor) so the
/// combined filter has its −3 dB point at the requested frequency.
public enum LowPassFilter {
    /// - Parameters:
    ///   - sampleRate: frames per second, measured from timestamps.
    ///   - cutoff: −3 dB frequency in hertz.
    public static func zeroLag(_ values: [Double], sampleRate: Double, cutoff: Double) -> [Double] {
        guard values.count >= 6, sampleRate > 0, cutoff > 0, cutoff < 0.4 * sampleRate else {
            return values
        }
        let dualPassCorrection = 0.802
        let wc = tan(Double.pi * cutoff / sampleRate) / dualPassCorrection
        let k1 = 2.0.squareRoot() * wc
        let k2 = wc * wc
        let a0 = k2 / (1 + k1 + k2)
        let a1 = 2 * a0
        let a2 = a0
        let k3 = 2 * a0 / k2
        let b1 = -2 * a0 + k3
        let b2 = 1 - 2 * a0 - k3

        func pass(_ x: [Double]) -> [Double] {
            var y = [Double](repeating: 0, count: x.count)
            // Start as if the signal had been sitting at its first value.
            y[0] = x[0]
            y[1] = a0 * x[1] + a1 * x[0] + a2 * x[0] + b1 * y[0] + b2 * x[0]
            for n in 2..<x.count {
                y[n] = a0 * x[n] + a1 * x[n - 1] + a2 * x[n - 2] + b1 * y[n - 1] + b2 * y[n - 2]
            }
            return y
        }

        // Pad both ends with an odd reflection so the edges settle before the
        // real samples start. About one cutoff period is enough.
        let pad = min(values.count - 1, max(6, Int((sampleRate / cutoff).rounded(.up))))
        let first = values[0]
        let last = values[values.count - 1]
        var padded: [Double] = []
        padded.reserveCapacity(values.count + 2 * pad)
        var i = pad
        while i >= 1 {
            padded.append(2 * first - values[i])
            i -= 1
        }
        padded.append(contentsOf: values)
        i = values.count - 2
        while i >= values.count - 1 - pad {
            padded.append(2 * last - values[i])
            i -= 1
        }

        let forward = pass(padded)
        let backward = Array(pass(Array(forward.reversed())).reversed())
        return Array(backward[pad..<(pad + values.count)])
    }
}
