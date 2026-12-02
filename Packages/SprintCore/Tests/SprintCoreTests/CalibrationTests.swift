import Foundation
import Testing
@testable import SprintCore

@Suite("Calibration")
struct CalibrationTests {
    @Test("Markers on both lines give a ground calibration")
    func picksGround() throws {
        let calibration = try LaneCalibration.fit(marks: TestScene.marks())
        #expect(calibration.kind == .ground)
        #expect(calibration.hasCheckMarks)
        #expect(calibration.maxResidual < 1e-6)
        #expect(CalibrationCheck(calibration).verdict == .good)
    }

    @Test("A near row alone gives a single-line calibration")
    func picksLine() throws {
        let calibration = try LaneCalibration.fit(marks: TestScene.marks(far: []))
        #expect(calibration.kind == .singleLine)
        #expect(calibration.maxResidual < 1e-6)
    }

    @Test("A planted foot between the lines is measured where it is")
    func footOnGround() throws {
        let calibration = try LaneCalibration.fit(marks: TestScene.marks())
        let pixel = TestScene.project(along: 7.3, across: 0.4, up: 0)
        let ground = try #require(calibration.groundPoint(atPixel: pixel))
        #expect(abs(ground.along - 7.3) < 1e-6)
        #expect(abs(ground.across - 0.4) < 1e-6)
    }

    @Test("The hip of a mid-lane athlete is measured correctly with a level phone")
    func hipMidLane() throws {
        let calibration = try LaneCalibration.fit(marks: TestScene.marks())
        for along in [0.0, 5.0, 12.5, 20.0] {
            let pixel = TestScene.project(along: along, across: 0.61, up: 1.0)
            let measured = try #require(calibration.along(atPixelX: pixel.x, across: 0.61))
            #expect(abs(measured - along) < 1e-6)
            let height = try #require(calibration.height(ofPixel: pixel, across: 0.61))
            #expect(abs(height - 1.0) < 0.01)
        }
    }

    @Test("One row of markers mis-measures a mid-lane athlete; two rows do not")
    func parallax() throws {
        let line = try LaneCalibration.fit(marks: TestScene.marks(far: []))
        let ground = try LaneCalibration.fit(marks: TestScene.marks())
        let pixel = TestScene.project(along: 0, across: 0.61, up: 1.0)
        let lineMeasured = try #require(line.along(atPixelX: pixel.x))
        let groundMeasured = try #require(ground.along(atPixelX: pixel.x, across: 0.61))
        let lineError = abs(lineMeasured)
        let groundError = abs(groundMeasured)
        // About a third of a metre at the ends of the 20 m for this camera.
        #expect(lineError > 0.3)
        #expect(groundError < 0.001)
    }

    @Test("A phone pitched 3 degrees costs about 3 cm at the ends")
    func pitchSensitivity() throws {
        let calibration = try LaneCalibration.fit(marks: TestScene.marks(pitchDegrees: 3))
        let pixel = TestScene.project(along: 20, across: 0.61, up: 1.0, pitchDegrees: 3)
        let measured = try #require(calibration.along(atPixelX: pixel.x, across: 0.61))
        #expect(abs(measured - 20) > 0.01)
        #expect(abs(measured - 20) < 0.05)
    }

    @Test("A mis-tapped marker is found and a re-tap is asked for")
    func retap() throws {
        var marks = TestScene.marks()
        // Move the near 10 m tap 40 pixels sideways (about 25 cm on the ground).
        marks[2].pixel.x += 40
        let calibration = try LaneCalibration.fit(marks: marks)
        let check = CalibrationCheck(calibration)
        #expect(check.verdict == .retap(worstMarkIndex: 2))
        #expect(check.maxResidual > 0.1)
    }

    @Test("A three-marker line fit cannot check itself")
    func uncheckedFit() throws {
        let calibration = try LaneCalibration.fit(marks: TestScene.marks(near: [0, 10, 20], far: []))
        #expect(CalibrationCheck(calibration).verdict == .unchecked)
    }

    @Test("Too few markers is an error, not a guess")
    func tooFew() {
        #expect(throws: CalibrationError.tooFewMarks(needed: 3, got: 2)) {
            _ = try LaneCalibration.fit(marks: TestScene.marks(near: [0, 20], far: []))
        }
    }

    @Test("Image scale matches the camera")
    func scale() throws {
        let calibration = try LaneCalibration.fit(marks: TestScene.marks())
        let pixel = TestScene.project(along: 10, across: 0.61, up: 1.0)
        let scale = try #require(calibration.pixelsPerMetre(atPixelX: pixel.x, across: 0.61))
        // 2742 px focal length over 18.11 m is about 151 px per metre.
        #expect(abs(scale - 151.4) < 0.5)
    }

    @Test("Split lines can be drawn back onto the frame")
    func pixelForDistance() throws {
        let ground = try LaneCalibration.fit(marks: TestScene.marks())
        let line = try LaneCalibration.fit(marks: TestScene.marks(far: []))
        let expectedMid = TestScene.project(along: 10, across: 0.61, up: 0).x
        let expectedNear = TestScene.project(along: 10, across: 0, up: 0).x
        let groundX = try #require(ground.pixelX(atMetres: 10))
        let lineX = try #require(line.pixelX(atMetres: 10))
        #expect(abs(groundX - expectedMid) < 0.01)
        #expect(abs(lineX - expectedNear) < 0.01)
    }
}
