import Foundation
import Testing
@testable import SprintCore

@Suite("Signal filters")
struct SignalTests {
    @Test("Hampel replaces a spike and leaves the rest")
    func hampelSpike() {
        var values = (0..<20).map { 0.1 * Double($0) }
        values[10] += 5
        let output = HampelFilter.apply(values)
        #expect(output.replaced == [10])
        #expect(abs(output.values[10] - 1.0) < 0.11)
        #expect(output.values[3] == values[3])
    }

    @Test("Low-pass keeps a slow signal and removes a fast one")
    func lowPass() {
        let rate = 240.0
        let ramp = (0..<480).map { 0.01 * Double($0) }
        let filteredRamp = LowPassFilter.zeroLag(ramp, sampleRate: rate, cutoff: 15)
        let rampError = zip(ramp, filteredRamp).map { abs($0 - $1) }.max() ?? 1
        #expect(rampError < 1e-3)

        let fast = (0..<480).map { sin(2 * Double.pi * 60 * Double($0) / rate) }
        let filteredFast = LowPassFilter.zeroLag(fast, sampleRate: rate, cutoff: 15)
        let residual = filteredFast[100..<380].map { abs($0) }.max() ?? 1
        #expect(residual < 0.01)
    }

    @Test("Low-pass is 3 dB down at the cutoff after both passes")
    func cutoffPoint() {
        let rate = 240.0
        let tone = (0..<960).map { sin(2 * Double.pi * 15 * Double($0) / rate) }
        let filtered = LowPassFilter.zeroLag(tone, sampleRate: rate, cutoff: 15)
        let amplitude = filtered[200..<760].map { abs($0) }.max() ?? 0
        #expect(abs(amplitude - 0.707) < 0.01)
    }
}

@Suite("Timing")
struct TimingTests {
    @Test("Crossing time is interpolated between frames")
    func interpolation() {
        let samples = [HipSample(time: 0, along: 0), HipSample(time: 1, along: 10)]
        #expect(SplitTimer.crossingTime(of: 5, in: samples) == 0.5)
        #expect(SplitTimer.crossingTime(of: 12, in: samples) == nil)
    }

    @Test("A backwards jitter cannot make the hip cross a line twice")
    func monotonic() {
        let samples = [
            HipSample(time: 0.0, along: 4.90),
            HipSample(time: 0.1, along: 5.02),
            HipSample(time: 0.2, along: 4.98),
            HipSample(time: 0.3, along: 5.10)
        ]
        #expect(SplitTimer.monotonic(samples).map { $0.along } == [4.90, 5.02, 5.10])
        let crossing = SplitTimer.crossingTime(of: 5, in: samples) ?? 0
        #expect(abs(crossing - 0.0833) < 0.001)
    }

    @Test("Top speed of a steady run is the running speed")
    func steadyTopSpeed() {
        let samples = (0..<240).map { HipSample(time: Double($0) / 240, along: 8.5 * Double($0) / 240) }
        let top = Kinematics.topSpeed(in: samples)
        #expect(abs((top?.speed ?? 0) - 8.5) < 1e-9)
    }

    @Test("A still athlete has no start")
    func noStart() {
        let noise = TestScene.noise(count: 480, amplitude: 0.004)
        let samples = noise.enumerated().map { HipSample(time: Double($0.offset) / 240, along: $0.element) }
        #expect(StartDetector().detect(in: samples) == nil)
    }

    @Test("A model sprint is timed end to end")
    func modelSprint() throws {
        // 240 fps, a camera at 160 px per metre, hip noise of up to 6 mm.
        let rate = 240.0
        let count = Int(4.2 * rate)
        let noise = TestScene.noise(count: count, amplitude: 0.006)
        var hip: [TimingAnalyser.HipObservation] = []
        for frame in 0..<count {
            let time = Double(frame) / rate
            let along = TestScene.runPosition(at: time) + noise[frame]
            hip.append(TimingAnalyser.HipObservation(
                time: time,
                pixel: Point2D(x: 100 + 160 * along, y: 700),
                confidence: 0.9
            ))
        }
        let marks = CalibrationLayout.nearDistances.map {
            CalibrationMark(line: .near, distance: $0, pixel: Point2D(x: 100 + 160 * $0, y: 900))
        }
        let calibration = try LaneCalibration.fit(marks: marks)
        let result = try TimingAnalyser.analyse(hip: hip, calibration: calibration)

        // The athlete first moves at 1.000 s. The start frame is where the
        // hip has moved 2 cm, which is about 0.067 s later.
        #expect(result.start.time > 1.0)
        #expect(abs(result.start.time - 1.067) < 0.01)
        // The constant-acceleration fit recovers the first movement.
        let onset = try #require(result.start.extrapolatedOnsetTime)
        #expect(abs(onset - 1.0) < 0.02)

        // Line crossings land within 2 ms of the model.
        let at5 = try #require(result.splits.at5)
        let at10 = try #require(result.splits.at10)
        let at20 = try #require(result.splits.at20)
        #expect(abs(result.start.time + at5 - TestScene.analyticCrossing(of: 5)) < 0.002)
        #expect(abs(result.start.time + at10 - TestScene.analyticCrossing(of: 10)) < 0.002)
        #expect(abs(result.start.time + at20 - TestScene.analyticCrossing(of: 20)) < 0.002)
        #expect(abs((result.splits.segment10to20 ?? 0) - 1.1875) < 0.003)

        // The model reaches about 8.72 m/s at 20 m.
        let top = try #require(result.topSpeed)
        #expect(abs(top.speed - 8.75) < 0.1)

        #expect(abs(result.frameRate - 240) < 0.01)
        #expect(result.flags == [.singleLineCalibration])
    }

    @Test("Low-confidence hip frames are bridged, not trusted")
    func bridging() {
        let values: [Double?] = [nil, 1, nil, nil, 4, nil]
        let times: [Double] = [0, 1, 2, 3, 4, 5]
        #expect(TimingAnalyser.bridge(values, times: times) == [1, 1, 2, 3, 4, 4])
        #expect(TimingAnalyser.bridge([nil, 2, nil], times: [0, 1, 2]) == nil)
    }
}

@Suite("Recording quality")
struct QualityTests {
    @Test("A missing frame shows up in the timeline")
    func droppedFrame() {
        var timestamps = (0..<240).map { Double($0) / 240 }
        timestamps.remove(at: 100)
        let timeline = FrameTimeline(timestamps: timestamps)
        #expect(timeline.droppedFrames == 1)
        #expect(abs(timeline.frameRate - 240) < 0.01)
        #expect(FrameTimeline(timestamps: (0..<240).map { Double($0) / 240 }).droppedFrames == 0)
    }

    @Test("Repeated frames are counted")
    func repeated() {
        #expect(RepeatedFrames.count(differences: [1.2, 0.9, 0, 1.1, 0]) == 2)
    }

    @Test("Profiles come from camera formats, best first")
    func profiles() {
        let proMax = [
            CameraFormat(width: 3840, height: 2160, maxFrameRate: 120),
            CameraFormat(width: 1920, height: 1080, maxFrameRate: 240),
            CameraFormat(width: 1920, height: 1080, maxFrameRate: 60)
        ]
        #expect(ProfileSelector.supportedProfiles(from: proMax) == [.detail, .speed, .basic])
        #expect(ProfileSelector.defaultProfile(from: proMax) == .detail)

        let lesser = [
            CameraFormat(width: 3840, height: 2160, maxFrameRate: 60),
            CameraFormat(width: 1920, height: 1080, maxFrameRate: 240)
        ]
        #expect(ProfileSelector.supportedProfiles(from: lesser) == [.speed, .basic])

        let old = [CameraFormat(width: 1920, height: 1080, maxFrameRate: 60)]
        #expect(ProfileSelector.supportedProfiles(from: old) == [.minimum])
    }

    @Test("Each metric decides from the recording whether it can be reported")
    func availability() {
        let visionJoints: Set<KeypointName> = [.leftHip, .rightHip, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle]
        let footJoints = visionJoints.union([.leftHeel, .rightHeel, .leftBigToe, .rightBigToe])

        let detail = RunQuality(frameRate: 120, pixelsPerMetre: 151, keypoints: footJoints, calibration: .ground)
        #expect(MetricGroup.ankleAndFoot.availability(for: detail) == .available)
        #expect(MetricGroup.contactAndFlight.availability(for: detail).isReported)
        #expect(MetricGroup.contactAndFlight.availability(for: detail) != .available)

        let speed = RunQuality(frameRate: 240, pixelsPerMetre: 76, keypoints: footJoints, calibration: .ground)
        #expect(MetricGroup.contactAndFlight.availability(for: speed) == .available)
        #expect(MetricGroup.ankleAndFoot.availability(for: speed) == .unavailable(reason: "Needs 4K or Foot Focus."))
        // A full 20 m view at 1080p: angles are reported, at low confidence.
        #expect(MetricGroup.jointAngles.availability(for: speed).isReported)
        #expect(MetricGroup.jointAngles.availability(for: speed) != .available)
        #expect(MetricGroup.jointAngles.availability(for: detail) == .available)

        // A track with only a hip, as the timing demo has, supports timing
        // and nothing that needs the legs.
        let hipOnly = RunQuality(frameRate: 240, pixelsPerMetre: 151, keypoints: [.midHip], calibration: .ground)
        #expect(MetricGroup.splitTimes.availability(for: hipOnly) == .available)
        #expect(!MetricGroup.jointAngles.availability(for: hipOnly).isReported)
        #expect(!MetricGroup.contactAndFlight.availability(for: hipOnly).isReported)

        let visionOnly = RunQuality(frameRate: 120, pixelsPerMetre: 151, keypoints: visionJoints, calibration: .ground)
        #expect(!MetricGroup.ankleAndFoot.availability(for: visionOnly).isReported)

        let slow = RunQuality(frameRate: 60, pixelsPerMetre: 76, keypoints: visionJoints, calibration: .none, phoneMoved: true)
        #expect(!MetricGroup.contactAndFlight.availability(for: slow).isReported)
        #expect(slow.flags == [.uncalibrated, .belowMinimumFrameRate, .phoneMoved])
    }
}
