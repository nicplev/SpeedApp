import Foundation
import Testing
@testable import SprintCore

/// How much the things a coach can get slightly wrong cost in distance and
/// time. These are geometry on the synthetic scene, not field results; they
/// say what to be careful about, and the field tests say how careful people
/// manage to be.
@Suite("What setup errors cost")
struct SetupSensitivityTests {
    /// Worst error in a mid-lane hip position at 0, 10 and 20 m over many
    /// calibrations whose markers were each tapped up to `pixels` out.
    static func worstError(scene: SyntheticScene, pixels: Double, trials: Int = 200) throws -> Double {
        let clean = scene.marks()
        let noise = SyntheticScene.noise(count: trials * clean.count * 2, amplitude: pixels)
        var worst = 0.0
        for trial in 0..<trials {
            var marks = clean
            for index in marks.indices {
                let base = (trial * clean.count + index) * 2
                marks[index].pixel.x += noise[base]
                marks[index].pixel.y += noise[base + 1]
            }
            let calibration = try LaneCalibration.fit(marks: marks, laneWidth: scene.laneWidth)
            for distance in [0.0, 10, 20] {
                let hip = scene.project(along: distance, across: scene.laneWidth / 2, up: 0.95)
                let measured = try #require(calibration.along(atPixelX: hip.x))
                worst = max(worst, abs(measured - distance))
            }
        }
        return worst
    }

    @Test("A marker tapped one pixel out costs about one pixel of track")
    func tapError() throws {
        // 4K: a pixel is about 0.64 cm of track. 1080p: about 1.3 cm.
        #expect(try Self.worstError(scene: .reference, pixels: 1) < 0.008)
        #expect(try Self.worstError(scene: .reference1080p, pixels: 1) < 0.015)
        // A fingertip on the small live preview is good to about five pixels
        // at best, which is why markers are tapped on a zoomed still.
        #expect(try Self.worstError(scene: .reference1080p, pixels: 5) > 0.05)
    }

    @Test("Running 20 cm off the middle of the lane costs about 11 cm at the ends")
    func laneDiscipline() throws {
        let scene = SyntheticScene.reference
        let calibration = try LaneCalibration.fit(marks: scene.marks(), laneWidth: scene.laneWidth)
        // 20 cm nearer the camera than mid-lane. The timing code assumes
        // mid-lane, because one camera cannot see how far away the hip is.
        let across = scene.laneWidth / 2 - 0.2
        let atStart = scene.project(along: 0, across: across, up: 0.95)
        let atMiddle = scene.project(along: 10, across: across, up: 0.95)
        let atFinish = scene.project(along: 20, across: across, up: 0.95)
        let start = try #require(calibration.along(atPixelX: atStart.x))
        let middle = try #require(calibration.along(atPixelX: atMiddle.x))
        let finish = try #require(calibration.along(atPixelX: atFinish.x))
        #expect(abs(start - (-0.112)) < 0.005)
        #expect(abs(middle - 10) < 0.001)
        #expect(abs(finish - 20.112) < 0.005)
    }

    @Test("That drift shortens the 20 m time by about 0.013 s")
    func laneDisciplineTime() throws {
        let scene = SyntheticScene.reference
        let calibration = try LaneCalibration.fit(marks: scene.marks(), laneWidth: scene.laneWidth)
        let straight = try TimingAnalyser.analyse(track: scene.poseTrack(), calibration: calibration)
        let drifted = try TimingAnalyser.analyse(
            track: scene.poseTrack(across: scene.laneWidth / 2 - 0.2),
            calibration: calibration
        )
        let difference = try #require(drifted.splits.at20) - (try #require(straight.splits.at20))
        // Nearer the camera the athlete looks to cover more ground, so the
        // 20 m line seems to arrive early.
        #expect(abs(difference - (-0.0127)) < 0.002)
        // The start is found from movement away from the set position, so
        // it does not shift; only the far line does.
        #expect(drifted.start.time == straight.start.time)
    }
}
