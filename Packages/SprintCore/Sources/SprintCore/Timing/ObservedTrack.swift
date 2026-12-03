import Foundation

/// Source frames supporting a hip crossing. Times use the decoded movie clock.
public struct CrossingEvidence: Codable, Hashable, Sendable {
    public enum Status: String, Codable, Sendable { case measured, trackingGap, notReached }
    public var distance: Double
    public var status: Status
    public var time: Double?
    public var beforeFrame: Int?
    public var afterFrame: Int?
    public var beforeTime: Double?
    public var afterTime: Double?
}

struct ObservedTrack {
    struct Frame {
        let index: Int
        let sample: HipSample
    }

    let sections: [[Frame]]
    let outliers: Int
    let missing: Int
    let longestGap: Double

    init(_ positions: [Double?], times: [Double], interval: Double, config: TimingConfiguration) {
        let known = positions.indices.filter { positions[$0] != nil }
        missing = positions.count - known.count
        var groups: [[Int]] = []
        var gap = 0.0
        for index in known {
            if let last = groups.last?.last {
                let elapsed = times[index] - times[last]
                gap = max(gap, elapsed)
                if elapsed <= config.maximumObservationGap {
                    groups[groups.count - 1].append(index)
                    continue
                }
            }
            groups.append([index])
        }
        longestGap = gap
        var count = 0
        sections = groups.map { indices in
            let source = indices.map { HipSample(time: times[$0], along: positions[$0]!) }
            guard let first = source.first, let last = source.last, source.count > 2 else {
                return zip(indices, source).map { Frame(index: $0, sample: $1) }
            }
            // Filter on a regular clock within a continuous section only, then sample
            // back at the observed PTS. No filter or crossing spans a long gap.
            let wanted = ((last.time - first.time) / interval).rounded()
            let steps = max(1, Int(min(wanted, Double(source.count * 10))))
            let step = (last.time - first.time) / Double(steps)
            let grid = (0...steps).map { first.time + Double($0) * step }
            let uniform = Self.interpolate(source, at: grid)
            let hampel = HampelFilter.apply(uniform, halfWindow: config.hampelHalfWindow, sigmas: config.hampelSigmas)
            count += hampel.replaced.count
            let filtered = LowPassFilter.zeroLag(hampel.values, sampleRate: 1 / step, cutoff: config.cutoff)
            let samples = zip(grid, filtered).map { HipSample(time: $0, along: $1) }
            let restored = Self.interpolate(samples, at: source.map(\.time))
            return zip(indices, restored).map { Frame(index: $0, sample: HipSample(time: times[$0], along: $1)) }
        }
        outliers = count
    }

    private static func interpolate(_ source: [HipSample], at times: [Double]) -> [Double] {
        var right = 1
        return times.map { t in
            while right < source.count - 1 && source[right].time < t { right += 1 }
            let a = source[right - 1], b = source[right]
            let weight = min(1, max(0, (t - a.time) / (b.time - a.time)))
            return a.along + weight * (b.along - a.along)
        }
    }

    func crossing(_ distance: Double, from start: Double) -> CrossingEvidence {
        var prior: Frame?
        var event = CrossingEvidence(distance: distance, status: .notReached)
        for section in sections {
            var firstInSection = true
            for frame in section where frame.sample.time >= start {
                defer { prior = frame; firstInSection = false }
                guard let previous = prior, previous.sample.along < distance, frame.sample.along >= distance else { continue }
                event.beforeFrame = previous.index
                event.afterFrame = frame.index
                event.beforeTime = previous.sample.time
                event.afterTime = frame.sample.time
                if firstInSection {
                    event.status = .trackingGap
                } else {
                    let fraction = (distance - previous.sample.along) / (frame.sample.along - previous.sample.along)
                    event.time = previous.sample.time + fraction * (frame.sample.time - previous.sample.time)
                    event.status = .measured
                }
                return event
            }
        }
        return event
    }
}
