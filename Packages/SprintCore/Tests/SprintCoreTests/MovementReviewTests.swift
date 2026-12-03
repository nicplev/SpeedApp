import Testing
@testable import SprintCore

@Test("Coach and CSV use the same side-specific landmarks and withhold an uncertain point")
func coachAngles() throws {
    func point(_ x: Double, _ y: Double) -> Keypoint { Keypoint(position:.init(x:x,y:y),confidence:0.9) }
    var frame = PoseFrame(time:0,keypoints:[.leftHip:point(0,0), .leftKnee:point(0,50), .leftAnkle:point(50,50)])
    let reading = try #require(ProjectedAngles.reading(frame,joint:.knee,side:.left))
    #expect(reading.degrees == 90 && reading.landmarks.count == 3)
    #expect(ProjectedAngles.reading(frame,joint:.knee,side:.right) == nil)
    #expect(ProjectedAngles.reading(frame,joint:.elbow,side:.left) == nil)
    frame.keypoints[.leftKnee]?.confidence = 0.2
    #expect(ProjectedAngles.reading(frame,joint:.knee,side:.left) == nil)
}

@Test("Crossing jump rejects a frame belonging to a different video clock")
func stationFrameClock() throws {
    let scene = SyntheticScene.reference
    var track = scene.poseTrack()
    let timing = try TimingAnalyser.analyse(track:track,calibration:LaneCalibration.fit(marks:scene.marks()))
    let i = try #require(MovementReview.stationFrame(5,track:track,timing:timing))
    track.frames[i].time += 0.1
    #expect(MovementReview.stationFrame(5,track:track,timing:timing) == nil)
    #expect(MovementReview.stationFrame(5,track:track,timing:nil) == nil)
}
