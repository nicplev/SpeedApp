import CoreMedia
import CoreVideo
import Foundation
import PoseKit
import SprintCore
import Testing
@testable import AnalysisKit

/// The clip-to-time path on a real video file with a known answer.
@Suite("Clip pipeline", .serialized)
struct ClipPipelineTests {
    static func temporaryURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("sprint-\(name)-\(UUID().uuidString).mov")
    }

    static func calibration() throws -> LaneCalibration {
        let scene = SyntheticClip.scene
        return try LaneCalibration.fit(marks: scene.marks(), laneWidth: scene.laneWidth)
    }

    @Test("Every frame comes back, in order, with the timestamp it was written with")
    func timestamps() async throws {
        let url = Self.temporaryURL("timestamps")
        defer { try? FileManager.default.removeItem(at: url) }
        try await SyntheticClip.write(to: url, duration: 1)

        var times: [Double] = []
        try await ClipReader(url: url).forEachFrame { _, time in
            times.append(time.seconds)
        }
        #expect(times.count == 240)
        let first = try #require(times.first)
        #expect(abs(first) < 1e-6)
        let worstGapError = zip(times.dropFirst(), times)
            .map { abs(($0 - $1) - 1.0 / 240) }
            .max() ?? 1
        #expect(worstGapError < 1e-6)
        let info = try await ClipReader(url: url).info()
        #expect(info.width == 960)
        #expect(info.height == 540)
    }

    @Test("A clip of the model sprint is timed to within a hundredth of a second")
    func modelSprint() async throws {
        let url = Self.temporaryURL("sprint")
        defer { try? FileManager.default.removeItem(at: url) }
        try await SyntheticClip.write(to: url)

        let pipeline = TimingPipeline(estimator: DotPoseEstimator())
        let output = try await pipeline.run(clip: url, calibration: try Self.calibration())

        let scene = SyntheticClip.scene
        let expected = scene.analyticCrossing(of: 20) - output.timing.start.time
        let measured = try #require(output.timing.splits.at20)
        #expect(abs(measured - expected) < 0.01)
        #expect(abs(output.timing.frameRate - 240) < 0.5)
        #expect(output.track.frames.count == 1056)
        // The athlete stayed inside the crop the whole way: no frame lost.
        #expect(output.timing.bridgedFrames == 0)
        #expect(output.timing.flags.isEmpty)
        #expect(output.track.estimatorID == "test-dot")

        // Optional: leave the clip behind as a sample folder for trying the
        // sprintbench tool. Set SPRINTBENCH_SAMPLE_DIR to a folder path.
        if let path = ProcessInfo.processInfo.environment["SPRINTBENCH_SAMPLE_DIR"] {
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let video = folder.appendingPathComponent("video.mov")
            try? FileManager.default.removeItem(at: video)
            try FileManager.default.copyItem(at: url, to: video)
            try JSONEncoder().encode(scene.marks()).write(to: folder.appendingPathComponent("marks.json"))
            try JSONEncoder().encode(output.track).write(to: folder.appendingPathComponent("pose.json"))
        }
    }

    @Test("An athlete who stands tall before the run has their height read with the timing")
    func standingHeight() throws {
        let scene = SyntheticClip.scene
        let track = scene.poseTrack(standingHeight: 1.78)
        let output = try TimingPipeline.measure(
            track: track,
            keypoints: Set(KeypointName.allCases),
            calibration: try Self.calibration()
        )
        let estimate = try #require(output.standingHeight)
        // A 540-line picture: one pixel is 2.6 cm, the reading is better.
        #expect(abs(estimate.height - 1.78) < 0.01)
        // Only the stand before the start is read, never the run.
        #expect(estimate.duration < output.timing.start.time)

        // The usual clip opens with the athlete already set: no reading.
        let plain = try TimingPipeline.measure(
            track: scene.poseTrack(),
            keypoints: [.midHip],
            calibration: try Self.calibration()
        )
        #expect(plain.standingHeight == nil)
        #expect(plain.timing.splits == output.timing.splits)
    }

    @Test("A frame missing from the file is flagged, and the time still holds")
    func droppedFrame() async throws {
        let url = Self.temporaryURL("dropped")
        defer { try? FileManager.default.removeItem(at: url) }
        // Three frames gone mid-run, as a stalled writer would leave them.
        try await SyntheticClip.write(to: url, skipping: [600, 601, 602])

        let pipeline = TimingPipeline(estimator: DotPoseEstimator())
        let output = try await pipeline.run(clip: url, calibration: try Self.calibration())

        #expect(output.quality.droppedFrames == 3)
        #expect(output.timing.flags.contains(.framesDropped))
        // Times come from timestamps, not frame counts, so a gap does not
        // stretch or shrink the split.
        let scene = SyntheticClip.scene
        let expected = scene.analyticCrossing(of: 20) - output.timing.start.time
        let measured = try #require(output.timing.splits.at20)
        #expect(abs(measured - expected) < 0.01)
    }

    @Test("The athlete is found again after the pose model loses them")
    func lostAndFound() async throws {
        let url = Self.temporaryURL("lost")
        defer { try? FileManager.default.removeItem(at: url) }
        // A quarter of a second with nothing to see, at full speed: the
        // athlete travels about 2 m and leaves the old crop.
        let hidden = Set(700..<760)
        try await SyntheticClip.write(to: url, hiddenFrames: hidden)

        let pipeline = TimingPipeline(estimator: DotPoseEstimator())
        let output = try await pipeline.run(clip: url, calibration: try Self.calibration())

        let found = output.track.frames.filter { $0.hipCentre != nil }.count
        #expect(found == output.track.frames.count - hidden.count)
        let scene = SyntheticClip.scene
        let expected = scene.analyticCrossing(of: 20) - output.timing.start.time
        let measured = try #require(output.timing.splits.at20)
        #expect(abs(measured - expected) < 0.01)
    }
    @Test("An ambiguous second athlete cannot take over the measured track")
    func ambiguityStopsTrack() async throws {
        let url = Self.temporaryURL("ambiguous")
        defer { try? FileManager.default.removeItem(at: url) }
        try await SyntheticClip.write(to: url, frameRate: 60, duration: 3)
        let track = try await TimingPipeline(estimator: AmbiguousAtTwoSeconds()).track(clip: url)
        #expect(track.frames.contains { $0.multiplePeople == true })
        #expect(track.frames.contains { $0.time < 2 && $0.hipCentre != nil })
        #expect(track.frames.filter { $0.time >= 2 }.allSatisfy { $0.hipCentre == nil })
    }

}

private struct AmbiguousAtTwoSeconds: PoseEstimator {
    let id = "ambiguous-fixture"
    let keypoints: Set<KeypointName> = [.midHip]
    func estimate(in frame: CVPixelBuffer, region: CGRect, at time: CMTime) async throws -> PoseFrame {
        var result = try await DotPoseEstimator().estimate(in: frame, region: region, at: time)
        if time.seconds >= 2 { result.multiplePeople = true }
        return result
    }
}
