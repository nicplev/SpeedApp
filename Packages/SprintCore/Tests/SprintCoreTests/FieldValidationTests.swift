import Foundation
import Testing
@testable import SprintCore

@Suite("Field validation")
struct FieldValidationTests {
    private let scene = SyntheticScene.reference

    private func measure(_ track: PoseTrack) throws -> TimingResult {
        try TimingAnalyser.analyse(track: track, calibration: LaneCalibration.fit(marks: scene.marks()))
    }

    @Test("Four beam planes retain original frame indices and interpolated movie times")
    func stationEvidence() throws {
        let track = scene.poseTrack()
        let result = try measure(track)
        let events = try #require(result.crossings)
        #expect(events.map(\.distance) == [0, 5, 10, 20])
        for event in events {
            let before = try #require(event.beforeFrame)
            let after = try #require(event.afterFrame)
            let time = try #require(event.time)
            #expect(event.status == .measured)
            #expect(event.beforeTime == track.frames[before].time && event.afterTime == track.frames[after].time)
            #expect(track.frames[before].time <= time && time <= track.frames[after].time)
            #expect(abs(time - scene.analyticCrossing(of: event.distance)) < 0.003)
        }
        let finish = try #require(events.last?.time)
        let curve = try #require(result.courseSpeeds)
        #expect(curve.allSatisfy { $0.time <= finish && $0.along <= 20 })
        #expect(curve.max { $0.speed < $1.speed } == result.topSpeed)
    }

    @Test("A missing hip and a low confidence hip have identical clock and crossing semantics", arguments: [true, false])
    func missingAtPlane(noHip: Bool) throws {
        var track = scene.poseTrack()
        let plane = scene.analyticCrossing(of: 10)
        for i in track.frames.indices where abs(track.frames[i].time - plane) < 0.32 {
            if noHip { track.frames[i].keypoints = [:] }
            else { track.frames[i].keypoints[.midHip]?.confidence = 0.02 }
        }
        let result = try measure(track)
        #expect(result.crossings?[2].status == .trackingGap && result.splits.at10 == nil)
        #expect(result.splits.at5 != nil && result.splits.at20 != nil)
        #expect(result.topSpeed == nil && result.courseSpeeds == [])
        #expect(result.flags.contains(.trackingGap))
        #expect(!result.flags.contains(.framesDropped) && abs(result.frameRate - 240) < 0.01)
    }

    @Test("A brief absence retains measured endpoints rather than manufacturing pose frames")
    func shortGap() throws {
        var track = scene.poseTrack()
        let i = Int(scene.analyticCrossing(of: 5) * 240)
        for n in (i-1)...(i+1) { track.frames[n].keypoints = [:] }
        let result = try measure(track)
        #expect(result.crossings?[1].beforeFrame == i-2 && result.crossings?[1].afterFrame == i+2)
        #expect(result.bridgedFrames == 3 && !result.flags.contains(.trackingGap))
    }

    @Test("No finish or invalid clock cannot produce a course peak")
    func incomplete() throws {
        var track = scene.poseTrack(duration: 2.9)
        let incomplete = try measure(track)
        #expect(incomplete.topSpeed == nil && incomplete.crossings?.last?.status == .notReached)
        track.frames[25].time = track.frames[24].time
        #expect(throws: TimingError.invalidTimeline) { try measure(track) }
    }

    @Test("Previously stored results open without crossing evidence")
    func legacy() throws {
        let encoded = try JSONEncoder().encode(measure(scene.poseTrack()))
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for key in ["crossings", "courseSpeeds", "longestObservationGap"] { object.removeValue(forKey: key) }
        let decoded = try JSONDecoder().decode(TimingResult.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.crossings == nil && decoded.splits.at20 != nil)
    }

    @Test("Gate clock accepts missing stations and rejects reversed or nonfinite readings")
    func gateClock() {
        #expect(GateReadings(at5: 1.0, at20: 3.0).valid)
        #expect(!GateReadings(at5: 2, at20: 1).valid)
        #expect(!GateReadings(at10: .nan).valid)
        #expect(!GateReadings(at5: 0).valid)
    }

    @Test("CSV separates movement, gate clock and paired differences and retains rejected attempts")
    func csv() throws {
        let result = try measure(scene.poseTrack())
        var trial = FieldTrial(id: UUID(), sessionID: UUID(), date: Date(), athlete: " =TEST\"Coach", conditions: .init(),
            profile: .speed, laneWidth: 1.22, model: "test", analysis: "pilot", demo: true)
        trial.crossings = result.crossings ?? []
        trial.startPTS = result.start.time
        trial.state = .review
        let app = try #require(trial.interval(from: 0, to: 20))
        let gates = GateReadings(at20: app + 0.125)
        #expect(app != result.splits.at20)
        let csv = TrialCSV.sessions([(trial, gates)])
        #expect(csv.contains("app_minus_gate_0_20_s") && csv.contains("-0.125"))
        #expect(csv.contains("\"' =TEST\"\"Coach\""))
        #expect(TrialCSV.events([(trial, gates)]).components(separatedBy: "\r\n").count == 6)
        trial.state = .rejected
        trial.crossings = []
        #expect(TrialCSV.sessions([(trial, GateReadings())]).contains(",rejected,"))
        #expect(TrialCSV.events([(trial, GateReadings())]).contains(",20,unavailable,"))
    }
    @Test("Projected flexion is zero at extension and blanks weak or short segments")
    func angles() {
        var frame = PoseFrame(time: 1, keypoints: [:])
        func point(_ x: Double, _ y: Double) -> Keypoint { Keypoint(position: .init(x: x, y: y), confidence: 0.9) }
        func knee() -> Double? { ProjectedAngles.flexion(frame, proximal: .leftHip, joint: .leftKnee, distal: .leftAnkle) }
        frame.keypoints = [.leftHip: point(30,0), .leftKnee: point(30,40), .leftAnkle: point(30,80)]
        #expect(knee() == 0)
        frame.keypoints[.leftAnkle] = point(70,40)
        #expect(knee() == 90)
        frame.keypoints[.leftAnkle]?.confidence = 0.2
        #expect(knee() == nil)
        frame.keypoints[.leftAnkle] = point(30,41)
        #expect(knee() == nil)
    }

}
