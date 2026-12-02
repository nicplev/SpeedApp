import Foundation
import Testing
@testable import SprintCore

@Suite("Ready and auto-stop")
struct RunMonitorTests {
    /// Feeds the monitor a look every 15th of a second, as the live monitor
    /// does, and collects what it asked for.
    static func play(
        _ monitor: inout RunMonitor,
        from start: Double = 0,
        until end: Double,
        along: (Double) -> Double?
    ) -> [(time: Double, action: RunMonitor.Action)] {
        var events: [(Double, RunMonitor.Action)] = []
        var step = 0
        while true {
            let time = start + Double(step) / 15
            if time > end {
                break
            }
            let action = monitor.update(time: time, along: along(time))
            if action != .none {
                events.append((time, action))
            }
            step += 1
        }
        return events
    }

    @Test("A set athlete gets Ready after a second, and the clip stops a second past the finish")
    func wholeRun() throws {
        // Set from the first look, away at 3 s.
        let scene = SyntheticScene(runStart: 3)
        var monitor = RunMonitor()
        let events = Self.play(&monitor, until: 12) { scene.runPosition(at: $0) }

        #expect(events.count == 2)
        let ready = try #require(events.first)
        #expect(ready.action == .startRecording)
        #expect(abs(ready.time - 1.0) < 0.07)

        let stop = try #require(events.last)
        #expect(stop.action == .stopRecording(.passedFinish))
        let expected = scene.analyticCrossing(of: 20) + 1.0
        #expect(stop.time >= expected)
        #expect(stop.time - expected < 0.14)
        #expect(monitor.phase == .finished)

        // The clip opens with the athlete set for well over the half second
        // the start detector needs.
        #expect(scene.runStart - ready.time > 0.5)
    }

    @Test("Small sway at the start does not break Ready")
    func sway() {
        var monitor = RunMonitor()
        let events = Self.play(&monitor, until: 3) { time in
            -0.3 + 0.04 * sin(time * 9)
        }
        #expect(events.map { $0.action } == [.startRecording])
        #expect(monitor.phase == .ready)
    }

    @Test("Someone walking about never gets Ready")
    func walking() {
        var monitor = RunMonitor()
        let events = Self.play(&monitor, until: 6) { time in
            -2 + 0.5 * time
        }
        #expect(events.isEmpty)
    }

    @Test("Someone standing at the finish never gets Ready")
    func wrongEnd() {
        var monitor = RunMonitor()
        let events = Self.play(&monitor, until: 5) { _ in 19.5 }
        #expect(events.isEmpty)
        #expect(monitor.phase == .searching)
    }

    @Test("An athlete who walks away after Ready has the clip thrown away")
    func walkAway() {
        var monitor = RunMonitor()
        let events = Self.play(&monitor, until: 6) { time in
            time < 2 ? -0.3 : -0.3 - 0.6 * (time - 2)
        }
        #expect(events.map { $0.action } == [.startRecording, .discardRecording])
        #expect(monitor.phase == .searching || monitor.phase == .settling)
    }

    @Test("An athlete lost from view mid-run stops on the timeout, and the clip is kept")
    func lostMidRun() throws {
        let scene = SyntheticScene(runStart: 3)
        var monitor = RunMonitor()
        let events = Self.play(&monitor, until: 20) { time in
            // The live look loses the athlete at full speed.
            time > 4.5 ? nil : scene.runPosition(at: time)
        }
        #expect(events.count == 2)
        let stop = try #require(events.last)
        #expect(stop.action == .stopRecording(.timeout))
        #expect(stop.time < 3 + 0.5 + 8.2)
    }

    @Test("Ready does not wait for ever")
    func readyTimeout() {
        var monitor = RunMonitor()
        let events = Self.play(&monitor, until: 40) { _ in -0.3 }
        // After the discard the athlete is still standing there, so the
        // watch starts again and Ready comes round a second time.
        #expect(events.prefix(2).map { $0.action } == [.startRecording, .discardRecording])
    }

    @Test("After a reset the monitor is ready for the next run")
    func reset() {
        let scene = SyntheticScene(runStart: 3)
        var monitor = RunMonitor()
        _ = Self.play(&monitor, until: 12) { scene.runPosition(at: $0) }
        #expect(monitor.phase == .finished)
        monitor.reset()
        let events = Self.play(&monitor, from: 100, until: 103) { _ in -0.3 }
        #expect(events.map { $0.action } == [.startRecording])
    }
}
