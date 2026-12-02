import Foundation
import Testing
@testable import SprintCore

@Suite("Framing")
struct FramingTests {
    @Test("A 70 degree lens needs about 17 m to hold 24 m of track")
    func distance() throws {
        let distance = try #require(Framing.distanceNeeded(horizontalFieldOfViewDegrees: 70))
        #expect(abs(distance - 17.14) < 0.01)
        // The brief's 10 to 15 m would crop the run.
        let at15 = try #require(Framing.spanCovered(horizontalFieldOfViewDegrees: 70, distance: 15))
        #expect(at15 < 21.1)
    }

    @Test("Distance and span are inverses")
    func roundTrip() throws {
        let distance = try #require(Framing.distanceNeeded(horizontalFieldOfViewDegrees: 63, span: 24))
        let span = try #require(Framing.spanCovered(horizontalFieldOfViewDegrees: 63, distance: distance))
        #expect(abs(span - 24) < 1e-9)
    }

    @Test("A nonsense field of view gives no answer")
    func nonsense() {
        #expect(Framing.distanceNeeded(horizontalFieldOfViewDegrees: 0) == nil)
        #expect(Framing.distanceNeeded(horizontalFieldOfViewDegrees: 180) == nil)
    }

    @Test("Foot length in pixels matches the plan's table")
    func foot() {
        #expect(abs(Framing.footLengthPixels(imageWidth: 1920) - 20.8) < 0.1)
        #expect(abs(Framing.footLengthPixels(imageWidth: 3840) - 41.6) < 0.1)
        #expect(abs(Framing.footLengthPixels(imageWidth: 1920, span: 6) - 83.2) < 0.1)
    }
}

@Suite("Synthetic scene")
struct SyntheticSceneTests {
    @Test("The demo pose track times the model sprint to within a hundredth")
    func demoTrack() throws {
        let scene = SyntheticScene.reference
        let calibration = try LaneCalibration.fit(marks: scene.marks(), laneWidth: scene.laneWidth)
        let result = try TimingAnalyser.analyse(track: scene.poseTrack(), calibration: calibration)

        // The app reports time from the threshold frame, so compare against
        // the analytic crossing measured from that same frame.
        let expected = scene.analyticCrossing(of: 20) - result.start.time
        let measured = try #require(result.splits.at20)
        #expect(abs(measured - expected) < 0.01)
        #expect(result.flags.isEmpty)
    }

    @Test("The 1080p scene is the 4K scene at half scale")
    func halfScale() {
        let big = SyntheticScene.reference.project(along: 20, across: 0.61, up: 0.95)
        let small = SyntheticScene.reference1080p.project(along: 20, across: 0.61, up: 0.95)
        #expect(abs(big.x / 2 - small.x) < 0.01)
        #expect(abs(big.y / 2 - small.y) < 0.01)
    }
}
