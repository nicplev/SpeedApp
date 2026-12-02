import Foundation
import Testing
@testable import SprintCore

@Suite("Step metrics")
struct StepTests {
    /// Four contacts, alternating legs. Times in seconds, positions in metres.
    static let events = [
        StepEvent(leg: .left, touchdownTime: 1.20, toeOffTime: 1.38, footAlong: 0.50, hipAlongAtTouchdown: 0.55),
        StepEvent(leg: .right, touchdownTime: 1.45, toeOffTime: 1.60, footAlong: 1.60, hipAlongAtTouchdown: 1.58),
        StepEvent(leg: .left, touchdownTime: 1.68, toeOffTime: 1.82, footAlong: 2.90, hipAlongAtTouchdown: 2.84),
        StepEvent(leg: .right, touchdownTime: 1.91, toeOffTime: 2.04, footAlong: 4.35, hipAlongAtTouchdown: 4.27)
    ]

    @Test("Each step follows the brief's definitions")
    func definitions() throws {
        let steps = StepTable.metrics(from: Self.events, legLength: 0.90)
        #expect(steps.count == 4)
        let second = steps[1]
        #expect(second.number == 2)
        let flight = try #require(second.flightTime)
        let length = try #require(second.stepLength)
        let relative = try #require(second.relativeStepLength)
        #expect(abs(second.contactTime - 0.15) < 1e-9)
        #expect(abs(flight - 0.08) < 1e-9)
        #expect(abs(length - 1.30) < 1e-9)
        #expect(abs(second.contactPosition - 0.02) < 1e-9)
        #expect(abs(relative - 1.30 / 0.90) < 1e-9)
        // The last contact has nothing after it to measure to.
        #expect(steps[3].flightTime == nil)
        #expect(steps[3].stepLength == nil)
    }

    @Test("Step velocity equals step length times step frequency")
    func velocity() throws {
        let step = StepTable.metrics(from: Self.events)[1]
        let velocity = try #require(step.velocity)
        let length = try #require(step.stepLength)
        let frequency = try #require(step.frequency)
        #expect(abs(velocity - length * frequency) < 1e-9)
        #expect(abs(velocity - 1.30 / 0.23) < 1e-9)
    }

    @Test("Averages can leave out the first step")
    func excludeFirstStep() throws {
        let steps = StepTable.metrics(from: Self.events)
        let all = StepAverages(steps: steps, in: 0..<10)
        let withoutFirst = StepAverages(steps: steps, in: 0..<10, excludingFirstStep: true)
        #expect(all.stepCount == 4)
        #expect(withoutFirst.stepCount == 3)
        let allContact = try #require(all.contactTime)
        let laterContact = try #require(withoutFirst.contactTime)
        #expect(abs(allContact - 0.15) < 1e-9)
        #expect(abs(laterContact - 0.14) < 1e-9)
    }

    @Test("A step belongs to the split its foot lands in")
    func splitMembership() {
        let steps = StepTable.metrics(from: Self.events)
        #expect(StepAverages(steps: steps, in: 0..<2).stepCount == 2)
        #expect(StepAverages(steps: steps, in: 10..<20).stepCount == 0)
        #expect(StepAverages(steps: steps, in: 10..<20).contactTime == nil)
    }

    @Test("Left and right contact asymmetry is a percentage of their mean")
    func asymmetry() throws {
        let steps = StepTable.metrics(from: Self.events)
        let averages = StepAverages(steps: steps, in: 0..<10)
        // Left contacts 0.18 and 0.14 (mean 0.16); right 0.15 and 0.13 (mean 0.14).
        let asymmetry = try #require(averages.contactTimeAsymmetry)
        #expect(abs(asymmetry - 100 * 0.02 / 0.15) < 1e-6)
    }

    @Test("Contacts that cannot be right are picked out")
    func implausible() {
        var events = Self.events
        // Step 3 on the same leg as step 2, and a 10 ms contact on step 2.
        events[2].leg = .right
        events[3].leg = .left
        events[1].toeOffTime = 1.46
        let failed = StepTable.implausibleSteps(in: StepTable.metrics(from: events))
        #expect(failed == [2, 3])
        #expect(StepTable.implausibleSteps(in: StepTable.metrics(from: Self.events)).isEmpty)
    }
}

@Suite("Baseline and trend")
struct BaselineTests {
    @Test("Change from baseline is a percentage")
    func percent() throws {
        let change = BaselineChange(baseline: 3.10, value: 2.97, smallestRealChange: nil)
        let percent = try #require(change.percent)
        #expect(abs(percent + 4.1935) < 0.001)
        #expect(change.reading == .noiseNotMeasured)
    }

    @Test("A change inside the noise is not called real")
    func noise() {
        #expect(BaselineChange(baseline: 3.10, value: 3.08, smallestRealChange: 0.04).reading == .withinNoise)
        #expect(BaselineChange(baseline: 3.10, value: 2.97, smallestRealChange: 0.04).reading == .realChange)
    }

    @Test("The accuracy page starts empty")
    func accuracyNotMeasured() {
        #expect(MeasuredAccuracy.notYetMeasured.entries.allSatisfy { !$0.isMeasured })
    }
}
