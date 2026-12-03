import Foundation

public struct SplitTimes: Sendable, Hashable, Codable {
    /// Seconds from the start frame to the hip crossing each line.
    public let at5: Double?
    public let at10: Double?
    public let at20: Double?

    public init(at5: Double?, at10: Double?, at20: Double?) {
        self.at5 = at5
        self.at10 = at10
        self.at20 = at20
    }

    public var segment0to5: Double? { at5 }
    public var segment5to10: Double? { difference(at10, at5) }
    public var segment0to10: Double? { at10 }
    public var segment10to20: Double? { difference(at20, at10) }

    /// Average speed over each 10 m split, in metres per second.
    public var speed0to10: Double? { at10.flatMap { $0 > 0 ? 10 / $0 : nil } }
    public var speed10to20: Double? { segment10to20.flatMap { $0 > 0 ? 10 / $0 : nil } }

    private func difference(_ later: Double?, _ earlier: Double?) -> Double? {
        guard let later, let earlier else {
            return nil
        }
        return later - earlier
    }
}

public enum SplitTimer {
    /// Drops every sample where the hip has moved backwards relative to the
    /// furthest point reached so far. Pose jitter can otherwise make the hip
    /// cross a line twice.
    public static func monotonic(_ samples: [HipSample]) -> [HipSample] {
        var out: [HipSample] = []
        var furthest = -Double.infinity
        for sample in samples where sample.along > furthest {
            out.append(sample)
            furthest = sample.along
        }
        return out
    }

    /// The moment the hip crosses `distance` metres, interpolated between the
    /// two frames either side of the line. Nil if the hip never gets there,
    /// or was already past it in the first sample.
    public static func crossingTime(of distance: Double, in samples: [HipSample]) -> Double? {
        let forward = monotonic(samples)
        guard forward.count >= 2 else {
            return nil
        }
        for index in 1..<forward.count {
            let before = forward[index - 1]
            let after = forward[index]
            if before.along < distance, after.along >= distance {
                let fraction = (distance - before.along) / (after.along - before.along)
                return before.time + fraction * (after.time - before.time)
            }
        }
        return nil
    }

    public static func splits(in samples: [HipSample], startTime: Double) -> SplitTimes {
        func split(_ distance: Double) -> Double? {
            guard let time = crossingTime(of: distance, in: samples), time > startTime else {
                return nil
            }
            return time - startTime
        }
        return SplitTimes(at5: split(5), at10: split(10), at20: split(20))
    }
}

public struct TopSpeed: Sendable, Hashable, Codable {
    /// Metres per second, averaged over the rolling window.
    public let speed: Double
    /// Middle of the fastest window: seconds on the clip's clock.
    public let time: Double
    /// Hip position at the middle of the fastest window, in metres.
    public let along: Double
}

public enum Kinematics {
    /// Fastest average hip speed over any `window` seconds. The brief sets
    /// the window at 0.1 s.
    public static func topSpeed(in samples: [HipSample], window: Double = 0.1) -> TopSpeed? {
        rollingSpeeds(in: samples, window: window).max { $0.speed < $1.speed }
    }

    public static func rollingSpeeds(in samples: [HipSample], window: Double = 0.1) -> [TopSpeed] {
        guard samples.count >= 2, window > 0 else { return [] }
        var speeds: [TopSpeed] = []
        var j = 0
        for i in samples.indices {
            if j < i {
                j = i
            }
            while j < samples.count, samples[j].time - samples[i].time < window - 1e-9 {
                j += 1
            }
            guard j < samples.count else {
                break
            }
            let elapsed = samples[j].time - samples[i].time
            guard elapsed > 0 else {
                continue
            }
            let speed = (samples[j].along - samples[i].along) / elapsed
            speeds.append(TopSpeed(
                    speed: speed,
                    time: (samples[i].time + samples[j].time) / 2,
                    along: (samples[i].along + samples[j].along) / 2
            ))
        }
        return speeds
    }

    /// Speed over consecutive windows, for the speed curve and for the
    /// plausibility checks. Each value sits at the middle of its window.
    public static func windowedSpeeds(in samples: [HipSample], window: Double = 0.1) -> [(time: Double, speed: Double)] {
        guard samples.count >= 2, window > 0 else {
            return []
        }
        var out: [(time: Double, speed: Double)] = []
        var i = 0
        while i < samples.count {
            var j = i
            while j < samples.count, samples[j].time - samples[i].time < window - 1e-9 {
                j += 1
            }
            guard j < samples.count else {
                break
            }
            let elapsed = samples[j].time - samples[i].time
            if elapsed > 0 {
                out.append((
                    time: (samples[i].time + samples[j].time) / 2,
                    speed: (samples[j].along - samples[i].along) / elapsed
                ))
            }
            i = j
        }
        return out
    }

    /// Largest change in windowed speed per second.
    public static func peakAcceleration(in samples: [HipSample], window: Double = 0.1) -> Double? {
        let speeds = windowedSpeeds(in: samples, window: window)
        guard speeds.count >= 2 else {
            return nil
        }
        var peak = -Double.infinity
        for index in 1..<speeds.count {
            let elapsed = speeds[index].time - speeds[index - 1].time
            if elapsed > 0 {
                peak = max(peak, (speeds[index].speed - speeds[index - 1].speed) / elapsed)
            }
        }
        return peak.isFinite ? peak : nil
    }
}
