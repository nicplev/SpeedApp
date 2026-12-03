import Foundation

/// A synthetic side-on scene: a pinhole camera looking across the lane, and a
/// model sprint. The tests assert against it, the Python mirror in
/// Tools/reference/reference.py builds the same one, and the app uses it for
/// the demo run in the Simulator, which has no camera.
///
/// It is geometry, not footage. Nothing measured on it is a field result.
public struct SyntheticScene: Sendable, Hashable {
    public var imageWidth: Double
    public var imageHeight: Double
    /// Focal length in pixels.
    public var focal: Double
    /// Distance from the camera back to the near lane line, in metres.
    public var cameraDistance: Double
    /// Lens height above the ground, in metres.
    public var cameraHeight: Double
    /// Where along the lane the camera is centred, in metres.
    public var cameraAlong: Double
    public var laneWidth: Double

    /// Model sprint: still until `runStart`, then speed rises as
    /// vmax·(1 − e^(−t/τ)).
    public var topSpeed: Double
    public var timeConstant: Double
    /// Hip position in the set position, in metres from the 0 m mark.
    public var setPosition: Double
    public var runStart: Double

    public init(
        imageWidth: Double = 3840,
        imageHeight: Double = 2160,
        focal: Double = 2742,
        cameraDistance: Double = 17.5,
        cameraHeight: Double = 1.2,
        cameraAlong: Double = 10,
        laneWidth: Double = CalibrationLayout.trackLaneWidth,
        topSpeed: Double = 9,
        timeConstant: Double = 0.9,
        setPosition: Double = -0.3,
        runStart: Double = 1
    ) {
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.focal = focal
        self.cameraDistance = cameraDistance
        self.cameraHeight = cameraHeight
        self.cameraAlong = cameraAlong
        self.laneWidth = laneWidth
        self.topSpeed = topSpeed
        self.timeConstant = timeConstant
        self.setPosition = setPosition
        self.runStart = runStart
    }

    /// The scene the tests and the Python mirror use: a 4K frame about 70°
    /// wide, 17.5 m back from the near lane line, 1.2 m high, centred on 10 m.
    public static let reference = SyntheticScene()

    /// The same scene at 1080p, as the Speed profile would record it.
    public static let reference1080p = SyntheticScene(imageWidth: 1920, imageHeight: 1080, focal: 1371)

    /// Projects a point in the world to pixels.
    public func project(along: Double, across: Double, up: Double, pitchDegrees: Double = 0) -> Point2D {
        let pitch = pitchDegrees * Double.pi / 180
        let x = along - cameraAlong
        let depth = cameraDistance + across
        let y = up - cameraHeight
        let depthInCamera = depth * cos(pitch) - y * sin(pitch)
        let yInCamera = depth * sin(pitch) + y * cos(pitch)
        return Point2D(
            x: imageWidth / 2 + focal * x / depthInCamera,
            y: imageHeight / 2 - focal * yInCamera / depthInCamera
        )
    }

    /// Where the calibration markers appear in the frame.
    public func marks(
        near: [Double] = CalibrationLayout.nearDistances,
        far: [Double] = CalibrationLayout.farDistances,
        pitchDegrees: Double = 0
    ) -> [CalibrationMark] {
        var marks: [CalibrationMark] = []
        for distance in near {
            marks.append(CalibrationMark(
                line: .near,
                distance: distance,
                pixel: project(along: distance, across: 0, up: 0, pitchDegrees: pitchDegrees)
            ))
        }
        for distance in far {
            marks.append(CalibrationMark(
                line: .far,
                distance: distance,
                pixel: project(along: distance, across: laneWidth, up: 0, pitchDegrees: pitchDegrees)
            ))
        }
        return marks
    }

    /// Hip position of the model sprint, in metres from the 0 m mark.
    public func runPosition(at time: Double, start: Double? = nil) -> Double {
        let start = start ?? runStart
        guard time > start else {
            return setPosition
        }
        let elapsed = time - start
        return setPosition + topSpeed * (elapsed - timeConstant * (1 - exp(-elapsed / timeConstant)))
    }

    /// When the model sprint crosses a distance, by bisection.
    public func analyticCrossing(of distance: Double, start: Double? = nil) -> Double {
        let start = start ?? runStart
        var low = start
        var high = start + 9
        for _ in 0..<80 {
            let mid = (low + high) / 2
            if runPosition(at: mid, start: start) < distance {
                low = mid
            } else {
                high = mid
            }
        }
        return (low + high) / 2
    }

    /// The body points a perfect pose model would return for someone
    /// standing tall, side-on to the camera, with both feet under the hips.
    ///
    /// Heights of the joints are fractions of standing height from Drillis
    /// and Contini's body segment table. The nose sits the standing-height
    /// rule's own allowance below the top of the head, so a reading of this
    /// figure tests the geometry and nothing else.
    public func standingFigure(
        height: Double,
        along: Double,
        across: Double? = nil
    ) -> [KeypointName: Keypoint] {
        let across = across ?? laneWidth / 2
        func at(_ up: Double) -> Keypoint {
            Keypoint(position: project(along: along, across: across, up: up), confidence: 1)
        }
        let nose = at(height - StandingHeightEstimator().noseToCrown)
        let shoulder = at(0.818 * height)
        let hip = at(0.530 * height)
        let knee = at(0.285 * height)
        let ankle = at(0.039 * height)
        return [
            .nose: nose,
            .leftShoulder: shoulder, .rightShoulder: shoulder,
            .leftHip: hip, .rightHip: hip, .midHip: hip,
            .leftKnee: knee, .rightKnee: knee,
            .leftAnkle: ankle, .rightAnkle: ankle
        ]
    }

    /// The pose track a perfect pose model would return for the model sprint:
    /// the hip only, mid-lane, at a steady height. Enough for timing.
    ///
    /// With `standingHeight`, the athlete first stands tall at the set
    /// position until `standingUntil` (the start of the run if nil), with
    /// every body point of `standingFigure`. The hip stays where it was down
    /// the lane, so the timing is the same with or without it.
    public func poseTrack(
        frameRate: Double = 240,
        duration: Double = 5,
        hipHeight: Double = 0.95,
        across: Double? = nil,
        standingHeight: Double? = nil,
        standingUntil: Double? = nil,
        estimatorID: String = "synthetic"
    ) -> PoseTrack {
        // Mid-lane unless told otherwise.
        let across = across ?? laneWidth / 2
        let standingEnd = min(standingUntil ?? runStart, runStart)
        let count = max(0, Int((duration * frameRate).rounded()))
        var frames: [PoseFrame] = []
        frames.reserveCapacity(count)
        for index in 0..<count {
            let time = Double(index) / frameRate
            if let standingHeight, time < standingEnd {
                frames.append(PoseFrame(
                    time: time,
                    keypoints: standingFigure(height: standingHeight, along: setPosition, across: across)
                ))
                continue
            }
            let hip = project(along: runPosition(at: time), across: across, up: hipHeight)
            frames.append(PoseFrame(
                time: time,
                keypoints: [.midHip: Keypoint(position: hip, confidence: 1)]
            ))
        }
        return PoseTrack(
            estimatorID: estimatorID,
            imageWidth: Int(imageWidth),
            imageHeight: Int(imageHeight),
            frames: frames
        )
    }

    /// Uniform noise in ±amplitude from a fixed-seed generator, so every run
    /// sees the same numbers.
    public static func noise(count: Int, amplitude: Double, seed: UInt64 = 20_261_202) -> [Double] {
        var state = seed
        var out: [Double] = []
        out.reserveCapacity(count)
        for _ in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let unit = Double(state >> 11) / 9_007_199_254_740_992.0
            out.append((unit - 0.5) * 2 * amplitude)
        }
        return out
    }
}
