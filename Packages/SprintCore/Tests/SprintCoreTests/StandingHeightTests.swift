import Foundation
import Testing
@testable import SprintCore

/// Standing height from the calibrated picture. Geometry on the synthetic
/// scene: what the rule accepts and refuses, and what the things it cannot
/// see (where in the lane the athlete stands, pose noise) cost.
@Suite("Standing height")
struct StandingHeightTests {
    static let height = 1.78

    static func calibration(_ scene: SyntheticScene = TestScene.scene) throws -> LaneCalibration {
        try LaneCalibration.fit(marks: scene.marks(), laneWidth: scene.laneWidth)
    }

    /// Frames of someone standing tall and still.
    static func standing(
        scene: SyntheticScene = TestScene.scene,
        height: Double = StandingHeightTests.height,
        along: Double = -0.3,
        across: Double? = nil,
        from start: Double = 0,
        seconds: Double = 1,
        frameRate: Double = 120
    ) -> [PoseFrame] {
        let count = Int((seconds * frameRate).rounded()) + 1
        return (0..<count).map { index in
            PoseFrame(
                time: start + Double(index) / frameRate,
                keypoints: scene.standingFigure(height: height, along: along, across: across)
            )
        }
    }

    /// A figure built from points in the world: metres down the lane and
    /// metres up, mid-lane.
    static func figure(
        scene: SyntheticScene = TestScene.scene,
        nose: (Double, Double),
        shoulder: (Double, Double),
        hip: (Double, Double),
        knee: (Double, Double),
        ankle: (Double, Double)
    ) -> [KeypointName: Keypoint] {
        func at(_ point: (Double, Double)) -> Keypoint {
            Keypoint(
                position: scene.project(along: point.0, across: scene.laneWidth / 2, up: point.1),
                confidence: 1
            )
        }
        return [
            .nose: at(nose),
            .leftShoulder: at(shoulder), .rightShoulder: at(shoulder),
            .leftHip: at(hip), .rightHip: at(hip),
            .leftKnee: at(knee), .rightKnee: at(knee),
            .leftAnkle: at(ankle), .rightAnkle: at(ankle)
        ]
    }

    @Test("An athlete standing tall mid-lane is read to within half a centimetre")
    func midLane() throws {
        let calibration = try Self.calibration()
        for height in [1.42, 1.78, 2.01] {
            let estimate = try #require(StandingHeightEstimator().estimate(
                frames: Self.standing(height: height),
                calibration: calibration
            ))
            #expect(abs(estimate.height - height) < 0.005)
            #expect(abs(estimate.along - -0.3) < 0.01)
            #expect(abs(estimate.duration - 1) < 1e-9)
            #expect(estimate.frameCount == 121)
            #expect(estimate.spread < 1e-9)
            #expect(estimate.version == StandingHeightEstimator.version)
        }
    }

    @Test("Standing on either lane line instead of mid-lane costs about a centimetre")
    func laneSide() throws {
        let calibration = try Self.calibration()
        for across in [0.0, TestScene.laneWidth] {
            let estimate = try #require(StandingHeightEstimator().estimate(
                frames: Self.standing(across: across),
                calibration: calibration
            ))
            // 61 cm off mid-lane at 18 m is 3.4%, of the 43 cm between the
            // nose and the lens: about 1.5 cm.
            #expect(abs(estimate.height - Self.height) < 0.02)
        }
    }

    @Test("It reads the same anywhere along the lane")
    func alongTheLane() throws {
        let calibration = try Self.calibration()
        for along in [-2.0, 5.0, 10.0, 21.0] {
            let estimate = try #require(StandingHeightEstimator().estimate(
                frames: Self.standing(along: along),
                calibration: calibration
            ))
            #expect(abs(estimate.height - Self.height) < 0.005)
        }
    }

    @Test("One row of markers still reads within three centimetres")
    func singleLine() throws {
        let calibration = try LaneCalibration.fit(marks: TestScene.marks(far: []))
        let estimate = try #require(StandingHeightEstimator().estimate(
            frames: Self.standing(),
            calibration: calibration
        ))
        #expect(abs(estimate.height - Self.height) < 0.03)
    }

    @Test("Pose noise of two pixels at 1080p still reads within two centimetres")
    func noisy() throws {
        let scene = SyntheticScene.reference1080p
        let calibration = try Self.calibration(scene)
        var frames = Self.standing(scene: scene)
        let names = KeypointName.allCases
        let noise = SyntheticScene.noise(count: frames.count * names.count * 2, amplitude: 2)
        for index in frames.indices {
            for (offset, name) in names.enumerated() {
                guard var keypoint = frames[index].keypoints[name] else {
                    continue
                }
                let base = (index * names.count + offset) * 2
                keypoint.position.x += noise[base]
                keypoint.position.y += noise[base + 1]
                frames[index].keypoints[name] = keypoint
            }
        }
        let estimate = try #require(StandingHeightEstimator().estimate(frames: frames, calibration: calibration))
        #expect(abs(estimate.height - Self.height) < 0.02)
        #expect(estimate.spread > 0.005)
        // Noise must not throw away most of a clean stand.
        #expect(estimate.frameCount > 100)
    }

    @Test("A set position gives no reading")
    func crouch() throws {
        let calibration = try Self.calibration()
        // A two-point start: trunk well forward, knees bent.
        let set = Self.figure(
            nose: (0.25, 1.15),
            shoulder: (0.10, 1.10),
            hip: (-0.35, 0.80),
            knee: (-0.10, 0.45),
            ankle: (-0.30, 0.07)
        )
        let frames = (0...120).map { PoseFrame(time: Double($0) / 120, keypoints: set) }
        #expect(StandingHeightEstimator().estimate(frames: frames, calibration: calibration) == nil)
    }

    @Test("Bent knees under an upright trunk give no reading")
    func bentKnees() throws {
        let calibration = try Self.calibration()
        let squat = Self.figure(
            nose: (-0.30, 1.45),
            shoulder: (-0.30, 1.28),
            hip: (-0.30, 0.78),
            knee: (-0.05, 0.42),
            ankle: (-0.30, 0.07)
        )
        let frames = (0...120).map { PoseFrame(time: Double($0) / 120, keypoints: squat) }
        #expect(StandingHeightEstimator().estimate(frames: frames, calibration: calibration) == nil)
    }

    @Test("An athlete walking past upright gives no reading")
    func walking() throws {
        let calibration = try Self.calibration()
        let scene = TestScene.scene
        // 1.3 m/s, upright in every frame.
        let frames = (0...240).map { index -> PoseFrame in
            let time = Double(index) / 120
            return PoseFrame(
                time: time,
                keypoints: scene.standingFigure(height: Self.height, along: -2 + 1.3 * time)
            )
        }
        #expect(StandingHeightEstimator().estimate(frames: frames, calibration: calibration) == nil)
    }

    @Test("A stand shorter than half a second gives no reading")
    func tooShort() throws {
        let calibration = try Self.calibration()
        let frames = Self.standing(seconds: 0.3)
        #expect(StandingHeightEstimator().estimate(frames: frames, calibration: calibration) == nil)
    }

    @Test("A hip-only track gives no reading")
    func hipOnly() throws {
        let calibration = try Self.calibration()
        let track = TestScene.scene.poseTrack()
        #expect(StandingHeightEstimator().estimate(frames: track.frames, calibration: calibration) == nil)
    }

    @Test("Body points the pose model is unsure of are not used")
    func lowConfidence() throws {
        let calibration = try Self.calibration()
        var frames = Self.standing()
        for index in frames.indices {
            frames[index].keypoints[.nose]?.confidence = 0.1
        }
        #expect(StandingHeightEstimator().estimate(frames: frames, calibration: calibration) == nil)
    }

    @Test("The longest stand wins, and frames from the run are left out")
    func longestStand() throws {
        let calibration = try Self.calibration()
        // A short stand by someone tall, then a long one, then another after
        // the cut-off that must not count.
        let frames = Self.standing(height: 1.95, along: 0.8, from: 0, seconds: 0.6)
            + Self.standing(height: 1.70, along: -0.3, from: 2, seconds: 1.5)
            + Self.standing(height: 1.60, along: 3, from: 5, seconds: 4)
        let estimate = try #require(StandingHeightEstimator().estimate(
            frames: frames,
            calibration: calibration,
            before: 4.5
        ))
        #expect(abs(estimate.height - 1.70) < 0.005)
        #expect(abs(estimate.duration - 1.5) < 1e-9)
    }

    @Test("The live look's fifteen frames a second are enough")
    func liveLook() throws {
        let calibration = try Self.calibration()
        let estimate = try #require(StandingHeightEstimator().estimate(
            frames: Self.standing(frameRate: 15),
            calibration: calibration
        ))
        #expect(abs(estimate.height - Self.height) < 0.005)
        #expect(estimate.frameCount == 16)
    }

    @Test("Of two readings, the one from the longer stand is kept")
    func longerOfTwo() {
        let short = StandingHeightEstimate(height: 1.80, spread: 0.01, frameCount: 9, duration: 0.6, along: 0)
        let long = StandingHeightEstimate(height: 1.78, spread: 0.01, frameCount: 300, duration: 1.2, along: 0)
        #expect(StandingHeightEstimate.longer(short, long) == long)
        #expect(StandingHeightEstimate.longer(long, short) == long)
        #expect(StandingHeightEstimate.longer(nil, short) == short)
        #expect(StandingHeightEstimate.longer(long, nil) == long)
        #expect(StandingHeightEstimate.longer(nil, nil) == nil)
    }

    @Test("The model sprint's timing does not change when the athlete stands tall first")
    func timingUnchanged() throws {
        let calibration = try Self.calibration()
        let scene = TestScene.scene
        let plain = try TimingAnalyser.analyse(track: scene.poseTrack(), calibration: calibration)
        let standing = try TimingAnalyser.analyse(
            track: scene.poseTrack(standingHeight: Self.height),
            calibration: calibration
        )
        #expect(plain.start.time == standing.start.time)
        #expect(plain.splits == standing.splits)
    }

    @Test("A gap of more than six centimetres from the profile is reported, with its sign")
    func heightCheck() {
        #expect(HeightCheck(measured: 1.80, profile: 1.78) == .agrees)
        #expect(HeightCheck(measured: 1.73, profile: 1.78) == .agrees)
        guard case .differs(let taller) = HeightCheck(measured: 1.87, profile: 1.78) else {
            Issue.record("A 9 cm gap should not agree")
            return
        }
        #expect(abs(taller - 0.09) < 1e-9)
        guard case .differs(let shorter) = HeightCheck(measured: 1.60, profile: 1.78) else {
            Issue.record("An 18 cm gap should not agree")
            return
        }
        #expect(abs(shorter - -0.18) < 1e-9)
    }
}
