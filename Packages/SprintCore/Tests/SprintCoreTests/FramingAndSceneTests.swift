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

@Suite("Framing check")
struct FramingCheckTests {
    static func check(_ scene: SyntheticScene) throws -> FramingCheck {
        let calibration = try LaneCalibration.fit(marks: scene.marks(), laneWidth: scene.laneWidth)
        return try #require(FramingCheck(calibration: calibration, imageWidth: Int(scene.imageWidth)))
    }

    @Test("The reference scene is framed well")
    func reference() throws {
        let check = try Self.check(.reference)
        #expect(check.isGood)
        #expect(!check.runsRightToLeft)
        // 70 degrees at 17.5 m to the near line: about 25 m at mid-lane.
        #expect(abs(check.span - 25.4) < 0.2)
        #expect(abs(check.beforeStart - 2.7) < 0.2)
        #expect(abs(check.afterFinish - 2.7) < 0.2)
    }

    @Test("Too close, and both ends are cut short")
    func tooClose() throws {
        // The brief's 15 m, where a 70 degree lens holds about 21 m.
        let check = try Self.check(SyntheticScene(cameraDistance: 14.4))
        #expect(check.issues.count == 2)
        #expect(check.beforeStart < FramingCheck.neededBeforeStart)
        #expect(check.afterFinish < FramingCheck.neededAfterFinish + 0.5)
    }

    @Test("Aimed off-centre, and one end is cut short")
    func offCentre() throws {
        let check = try Self.check(SyntheticScene(cameraAlong: 12.5))
        #expect(check.issues == [.startNearEdge(visible: check.beforeStart)])
    }

    @Test("Much too far back is pointed out")
    func tooFar() throws {
        let check = try Self.check(SyntheticScene(cameraDistance: 24))
        #expect(check.issues == [.tooFarBack(span: check.span)])
    }

    @Test("Split lines run from one lane line to the other")
    func splitLines() throws {
        let scene = SyntheticScene.reference
        let calibration = try LaneCalibration.fit(marks: scene.marks(), laneWidth: scene.laneWidth)
        let line = try #require(calibration.splitLine(atMetres: 5))
        let near = scene.project(along: 5, across: 0, up: 0)
        let far = scene.project(along: 5, across: scene.laneWidth, up: 0)
        #expect(abs(line.from.x - near.x) < 0.01 && abs(line.from.y - near.y) < 0.01)
        #expect(abs(line.to.x - far.x) < 0.01 && abs(line.to.y - far.y) < 0.01)
    }
}
