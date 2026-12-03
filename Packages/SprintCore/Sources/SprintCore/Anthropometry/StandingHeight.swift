import Foundation

// Standing height from the calibrated picture.
//
// The calibration already says how high above the ground any body point is.
// A pose model finds the nose, not the top of the head, so the height is the
// nose's height plus a fixed allowance for the head above it.
//
// It is read only while the athlete stands tall and still. A crouch, a set
// position or a walk past the camera gives no reading at all.
//
// How good it can be, on the synthetic scene:
// - Which side of the lane the athlete stands on hardly matters. The error
//   is the lateral offset as a fraction of the camera distance, times how
//   far the nose is above or below the lens. A nose at 1.6 m, a lens at
//   1.2 m and 30 cm off mid-lane at 17.5 m is under a centimetre.
// - One pixel of nose position is 0.6 cm at 4K and 1.3 cm at 1080p. The
//   median over a second of standing does better than that.
// - What is left is the pose model itself: where it puts the nose, and how
//   far below the top of the head that is on this athlete. Not yet checked
//   against a tape measure; that is a job for the Phase 0 clips.
//
// The reading includes whatever is on the athlete's feet.

/// The athlete's standing height as read from one stretch of standing still.
public struct StandingHeightEstimate: Sendable, Hashable, Codable {
    /// Top of the head above the ground, in metres, shoes included.
    public let height: Double
    /// Frame-to-frame scatter of the reading, in metres (robust standard
    /// deviation).
    public let spread: Double
    /// Frames the reading is the median of.
    public let frameCount: Int
    /// How long the athlete stood, in seconds.
    public let duration: Double
    /// Where down the lane the athlete stood, in metres.
    public let along: Double
    /// The rule that produced this reading.
    public let version: String

    public init(
        height: Double,
        spread: Double,
        frameCount: Int,
        duration: Double,
        along: Double,
        version: String = StandingHeightEstimator.version
    ) {
        self.height = height
        self.spread = spread
        self.frameCount = frameCount
        self.duration = duration
        self.along = along
        self.version = version
    }

    /// The reading from the longer stand, when there are two to choose from:
    /// one from the live look before the recording and one from the clip.
    public static func longer(
        _ first: StandingHeightEstimate?,
        _ second: StandingHeightEstimate?
    ) -> StandingHeightEstimate? {
        guard let first else {
            return second
        }
        guard let second else {
            return first
        }
        return second.duration > first.duration ? second : first
    }
}

/// Finds a stretch where the athlete stands tall and still, and reads their
/// height from it.
///
/// Rule (standing-1.0-draft). A frame counts when:
/// 1. the nose, the hip, the shoulders (or the neck) and at least one knee
///    and ankle are found with confidence;
/// 2. the trunk is within `maximumLean` of upright;
/// 3. every leg that is found is within `maximumLean` of upright and bent
///    less than `maximumKneeBend` at the knee.
/// Frames that count are grouped into stands: the hip stays within
/// `stillTolerance` of where the stand began, with no gap longer than
/// `maximumGap`. The longest stand wins, if it lasts `minimumDuration`. The
/// height is the median over its frames of the nose's height above the
/// ground plus `noseToCrown`.
///
/// Every number is a draft to tune on Phase 0 clips.
public struct StandingHeightEstimator: Sendable, Hashable {
    public static let version = "standing-1.0-draft"

    /// Body points below this pose confidence are not used.
    public var minimumConfidence = 0.3
    /// From the nose point up to the top of the head, in metres. Adult head
    /// sizes vary by about a centimetre either way, and a pose model's nose
    /// point may sit a little off the tip of the nose.
    public var noseToCrown = 0.145
    /// Largest lean of the trunk or of a leg from upright, in degrees.
    public var maximumLean = 12.0
    /// Largest bend at the knee, in degrees. A straight leg is 0.
    public var maximumKneeBend = 20.0
    /// Hip movement down the lane that still counts as standing still, in
    /// metres.
    public var stillTolerance = 0.15
    /// Longest gap between two frames of the same stand, in seconds. Wide
    /// enough for the live look, which sees about fifteen frames a second.
    public var maximumGap = 0.25
    /// Shortest stand worth reading, in seconds.
    public var minimumDuration = 0.5
    public var minimumFrames = 5
    /// A stand whose readings scatter more than this is not reported, in
    /// metres.
    public var maximumSpread = 0.04
    /// Anything outside this is not a standing person, in metres.
    public var plausibleHeight: ClosedRange<Double> = 1.0...2.3

    public init() {}

    /// - Parameters:
    ///   - frames: pose frames in time order, from the clip or the live look.
    ///   - across: how far from the near lane line the athlete stands, in
    ///     metres. Nil means mid-lane.
    ///   - before: only frames earlier than this are used, for example the
    ///     start of the run.
    public func estimate(
        frames: [PoseFrame],
        calibration: LaneCalibration,
        across: Double? = nil,
        before: Double? = nil
    ) -> StandingHeightEstimate? {
        var best: [Reading] = []
        var current: [Reading] = []

        func keepIfLonger() {
            guard current.count >= minimumFrames, Self.duration(of: current) > Self.duration(of: best) else {
                return
            }
            best = current
        }

        for frame in frames {
            if let before, frame.time >= before {
                continue
            }
            guard let reading = reading(of: frame, calibration: calibration, across: across) else {
                continue
            }
            if let first = current.first, let last = current.last,
               reading.time - last.time <= maximumGap,
               reading.time >= last.time,
               abs(reading.along - first.along) <= stillTolerance {
                current.append(reading)
            } else {
                keepIfLonger()
                current = [reading]
            }
        }
        keepIfLonger()

        let duration = Self.duration(of: best)
        guard best.count >= minimumFrames, duration >= minimumDuration,
              let height = Statistics.median(best.map { $0.height }),
              let along = Statistics.median(best.map { $0.along }) else {
            return nil
        }
        let spread = Statistics.scaledMAD(best.map { $0.height }, around: height)
        guard spread <= maximumSpread else {
            return nil
        }
        return StandingHeightEstimate(
            height: height,
            spread: spread,
            frameCount: best.count,
            duration: duration,
            along: along
        )
    }

    // MARK: - One frame

    struct Reading {
        var time: Double
        var along: Double
        var height: Double
    }

    /// The height read from one frame, or nil if the athlete is not standing
    /// tall in it.
    func reading(of frame: PoseFrame, calibration: LaneCalibration, across: Double?) -> Reading? {
        func point(_ name: KeypointName) -> Point2D? {
            guard let keypoint = frame.keypoints[name], keypoint.confidence >= minimumConfidence else {
                return nil
            }
            return keypoint.position
        }

        guard let nose = point(.nose),
              let hipCentre = frame.hipCentre, hipCentre.confidence >= minimumConfidence else {
            return nil
        }
        let hip = hipCentre.position

        // Trunk: from the hip up to the shoulders, or the neck.
        let shoulders: Point2D
        if let left = point(.leftShoulder), let right = point(.rightShoulder) {
            shoulders = Point2D(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
        } else if let neck = point(.neck) {
            shoulders = neck
        } else {
            return nil
        }
        // y grows downwards, so above means smaller.
        guard nose.y < shoulders.y,
              let trunkLean = Self.lean(from: hip, to: shoulders), trunkLean <= maximumLean else {
            return nil
        }

        // Legs: every leg the model found has to be straight and upright.
        var legs = 0
        let sides: [(hip: KeypointName, knee: KeypointName, ankle: KeypointName)] = [
            (.leftHip, .leftKnee, .leftAnkle),
            (.rightHip, .rightKnee, .rightAnkle)
        ]
        for side in sides {
            guard let knee = point(side.knee), let ankle = point(side.ankle) else {
                continue
            }
            let top = point(side.hip) ?? hip
            guard let legLean = Self.lean(from: ankle, to: top), legLean <= maximumLean,
                  let bend = Self.bend(top: top, middle: knee, bottom: ankle), bend <= maximumKneeBend else {
                return nil
            }
            legs += 1
        }
        guard legs > 0 else {
            return nil
        }

        guard let along = calibration.along(atPixelX: hip.x, across: across),
              let noseHeight = calibration.height(ofPixel: nose, across: across) else {
            return nil
        }
        let height = noseHeight + noseToCrown
        guard plausibleHeight.contains(height) else {
            return nil
        }
        return Reading(time: frame.time, along: along, height: height)
    }

    // MARK: - Geometry in the frame

    private static func duration(of readings: [Reading]) -> Double {
        guard let first = readings.first, let last = readings.last else {
            return 0
        }
        return last.time - first.time
    }

    /// Angle from upright of the line from `lower` to `upper`, in degrees.
    /// Nil when `upper` is not above `lower` in the frame.
    static func lean(from lower: Point2D, to upper: Point2D) -> Double? {
        let rise = lower.y - upper.y
        guard rise > 0 else {
            return nil
        }
        return atan2(abs(upper.x - lower.x), rise) * 180 / Double.pi
    }

    /// How far a three-point limb is from straight, in degrees. 0 is
    /// straight. Nil when two of the points coincide.
    static func bend(top: Point2D, middle: Point2D, bottom: Point2D) -> Double? {
        let ax = top.x - middle.x
        let ay = top.y - middle.y
        let bx = bottom.x - middle.x
        let by = bottom.y - middle.y
        let lengths = (ax * ax + ay * ay).squareRoot() * (bx * bx + by * by).squareRoot()
        guard lengths > 1e-9 else {
            return nil
        }
        let cosine = max(-1, min(1, (ax * bx + ay * by) / lengths))
        return 180 - acos(cosine) * 180 / Double.pi
    }
}

/// The height read from the video beside the height on the athlete's
/// profile. A large gap means one of three things is wrong: the calibration,
/// the profile, or the reading.
///
/// This only catches a gross error. The reading is in shoes and good to a
/// few centimetres at best, so a calibration that is 2% out passes.
public enum HeightCheck: Sendable, Hashable {
    case agrees
    /// Video minus profile, in metres. Positive means the video reads taller.
    case differs(by: Double)

    /// Largest gap that still counts as agreeing, in metres. Draft: shoes
    /// add 1 to 3 cm and the reading itself is good to about 3 cm.
    public static let defaultTolerance = 0.06

    public init(measured: Double, profile: Double, tolerance: Double = HeightCheck.defaultTolerance) {
        let gap = measured - profile
        self = abs(gap) <= tolerance ? .agrees : .differs(by: gap)
    }
}
