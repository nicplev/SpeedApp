import Foundation

/// One hip position sample: when, and how far down the lane.
public struct HipSample: Sendable, Hashable, Codable {
    /// Seconds, from the frame's presentation timestamp.
    public var time: Double
    /// Metres down the lane from the 0 m mark.
    public var along: Double

    public init(time: Double, along: Double) {
        self.time = time
        self.along = along
    }
}

public struct StartResult: Sendable, Hashable, Codable {
    /// Index of the start frame in the samples given to the detector.
    public let index: Int
    /// Time zero for the run: the timestamp of the start frame.
    public let time: Double
    /// Hip position while the athlete was set, in metres.
    public let setPosition: Double
    /// Hip position noise while set, in metres (robust standard deviation).
    public let noise: Double
    /// The displacement that counted as movement for this run, in metres.
    public let onsetThreshold: Double
    /// Diagnostic only. Where a constant-acceleration fit through the first
    /// part of the run puts the very first movement. It is earlier than
    /// `time`, because any threshold is crossed a little after movement
    /// begins. Nil when the fit is not usable.
    public let extrapolatedOnsetTime: Double?
}

/// Finds the start of the run from hip movement. A manual tap is never the
/// timing start.
///
/// Rule (StartDetector 1.0-draft): the athlete is set during the first part
/// of the clip. The start frame is the first frame of the continuous movement
/// in which the hip moves more than `onsetThreshold` beyond the set position,
/// confirmed by the hip then staying more than `confirmThreshold` beyond it
/// for `sustain` seconds.
///
/// The thresholds are draft values. They matter: a hip accelerating at
/// 6 m/s² takes about 0.08 s to travel 2 cm, so the onset threshold shifts
/// every time by a few hundredths of a second. Tune them on Phase 0 clips and
/// keep them fixed afterwards so runs stay comparable.
public struct StartDetector: Sendable, Hashable {
    /// How long at the start of the clip the athlete is taken to be set.
    public var setWindow: Double = 0.5
    /// Displacement that marks the onset of movement, in metres.
    public var onsetThreshold: Double = 0.02
    /// Displacement that confirms a real start rather than a twitch, in metres.
    public var confirmThreshold: Double = 0.10
    /// How long the hip must stay beyond the confirm threshold, in seconds.
    public var sustain: Double = 0.10
    /// Thresholds are never set below this many noise standard deviations.
    public var noiseMultiplier: Double = 4

    public init() {}

    public func detect(in samples: [HipSample]) -> StartResult? {
        guard let first = samples.first else {
            return nil
        }
        let setSamples = samples.prefix(while: { $0.time <= first.time + setWindow }).map { $0.along }
        guard setSamples.count >= 3, let setPosition = Statistics.median(setSamples) else {
            return nil
        }
        let noise = Statistics.scaledMAD(setSamples, around: setPosition)
        let onset = max(onsetThreshold, noiseMultiplier * noise)
        let confirm = max(confirmThreshold, onset)

        // First sample beyond the confirm level that stays there.
        var confirmed: Int?
        var i = 0
        while i < samples.count {
            if samples[i].along - setPosition > confirm {
                var held = true
                var reachedEnd = false
                var j = i
                while j < samples.count {
                    if samples[j].time - samples[i].time >= sustain {
                        reachedEnd = true
                        break
                    }
                    if samples[j].along - setPosition <= confirm {
                        held = false
                        break
                    }
                    j += 1
                }
                if held && reachedEnd {
                    confirmed = i
                    break
                }
            }
            i += 1
        }
        guard let confirmedIndex = confirmed else {
            return nil
        }

        // Walk back to the first frame of this movement.
        var startIndex = confirmedIndex
        while startIndex > 0, samples[startIndex - 1].along - setPosition > onset {
            startIndex -= 1
        }

        return StartResult(
            index: startIndex,
            time: samples[startIndex].time,
            setPosition: setPosition,
            noise: noise,
            onsetThreshold: onset,
            extrapolatedOnsetTime: Self.extrapolatedOnset(
                samples: samples,
                from: startIndex,
                setPosition: setPosition
            )
        )
    }

    /// Under constant acceleration, displacement grows with the square of
    /// time, so its square root is a straight line that crosses zero at the
    /// first movement. Fits that line over the first 0.3 m of travel.
    private static func extrapolatedOnset(
        samples: [HipSample],
        from startIndex: Int,
        setPosition: Double
    ) -> Double? {
        var times: [Double] = []
        var roots: [Double] = []
        var i = startIndex
        while i < samples.count {
            let displacement = samples[i].along - setPosition
            if displacement > 0.30 {
                break
            }
            if displacement > 0 {
                times.append(samples[i].time)
                roots.append(displacement.squareRoot())
            }
            i += 1
        }
        guard times.count >= 5,
              let meanT = Statistics.mean(times),
              let meanR = Statistics.mean(roots) else {
            return nil
        }
        var sxx = 0.0
        var sxy = 0.0
        for (t, r) in zip(times, roots) {
            sxx += (t - meanT) * (t - meanT)
            sxy += (t - meanT) * (r - meanR)
        }
        guard sxx > 0 else {
            return nil
        }
        let slope = sxy / sxx
        guard slope > 0 else {
            return nil
        }
        return meanT - meanR / slope
    }
}
