import CoreMedia
import CoreVideo
import Foundation
import SprintCore
import Testing
@testable import AnalysisKit

/// The live path, minus the camera: every 16th frame of a clip goes through
/// the live athlete monitor into the run monitor, as it will on the phone.
@Suite("Live monitor", .serialized)
struct LiveMonitorTests {
    @Test("The start zone holds an athlete in the set position")
    func startZone() throws {
        let scene = SyntheticClip.scene
        let calibration = try ClipPipelineTests.calibration()
        let zone = try #require(AthleteRegion.startZone(
            calibration: calibration,
            imageWidth: Int(scene.imageWidth),
            imageHeight: Int(scene.imageHeight)
        ))
        let hip = scene.project(along: scene.setPosition, across: scene.laneWidth / 2, up: 0.95)
        let head = scene.project(along: 0.2, across: scene.laneWidth / 2, up: 1.8)
        let foot = scene.project(along: -1.2, across: scene.laneWidth / 2, up: 0)
        for point in [hip, head, foot] {
            #expect(zone.contains(CGPoint(x: point.x, y: point.y)))
        }
        // A crop, not the whole frame: about 4 m of a 25 m view.
        #expect(zone.width < scene.imageWidth / 4)
    }

    @Test("A clip played through the live path arms at Ready and stops after the finish")
    func liveRun() async throws {
        let url = ClipPipelineTests.temporaryURL("live")
        defer { try? FileManager.default.removeItem(at: url) }
        let runStart = 2.2
        try await SyntheticClip.write(to: url, duration: 6.8, runStart: runStart)

        let scene = SyntheticClip.scene
        let live = LiveAthleteMonitor(estimator: DotPoseEstimator(), calibration: try ClipPipelineTests.calibration())
        var monitor = RunMonitor()
        var events: [(time: Double, action: RunMonitor.Action)] = []
        var looks = 0
        var found = 0
        var index = 0

        try await ClipReader(url: url).forEachFrame { buffer, time in
            defer { index += 1 }
            guard index % 16 == 0 else {
                return
            }
            let sample = await withCheckedContinuation { (continuation: CheckedContinuation<LiveSample, Never>) in
                live.offer(buffer, at: time) { continuation.resume(returning: $0) }
            }
            looks += 1
            if sample.along != nil {
                found += 1
            }
            let action = monitor.update(time: sample.time, along: sample.along)
            if action != .none {
                events.append((sample.time, action))
            }
        }

        #expect(looks == 102)
        #expect(events.count == 2)
        let ready = try #require(events.first)
        #expect(ready.action == .startRecording)
        #expect(abs(ready.time - 1.0) < 0.08)
        // Armed with more than the half second of stillness the start
        // detector needs before the athlete goes.
        #expect(runStart - ready.time > 0.5)

        let stop = try #require(events.last)
        #expect(stop.action == .stopRecording(.passedFinish))
        let finish = scene.analyticCrossing(of: 20, start: runStart)
        #expect(stop.time >= finish + 1.0)
        #expect(stop.time < finish + 1.2)

        // The athlete was followed at a 15th of a second a look, at full
        // speed, until they ran out of the picture.
        let leftFrame = scene.analyticCrossing(of: 22.6, start: runStart)
        #expect(found >= Int(leftFrame * 15) - 1)
    }
}
