import Foundation

/// Decides when to start and stop writing the clip, from a light live look at
/// the athlete a few times a second.
///
/// It only decides when to record. It never times anything: the timing start
/// is found afterwards in the saved clip at full frame rate, so nothing here
/// has to be precise.
///
/// Rule (RunMonitor 1.0-draft):
/// 1. The athlete is still near the start for `stillFor` seconds: Ready.
///    Recording starts, so the clip opens with the athlete set.
/// 2. The hip leaves the set position by more than `goDistance`: Running.
/// 3. `stopAfterFinish` seconds after the hip passes the finish: stop.
/// If Ready goes on too long, or the athlete walks away, the recording is
/// thrown away and the watch starts again. If the athlete is lost mid-run,
/// the recording stops on a timeout and is still analysed.
///
/// Every number is a draft to tune on Phase 0 clips.
public struct RunMonitor: Sendable, Hashable {
    public enum Phase: String, Sendable, Hashable {
        /// No athlete near the start, or the athlete is still moving about.
        case searching
        /// An athlete is near the start and has begun to hold still.
        case settling
        /// Still for long enough. Recording is running.
        case ready
        case running
        /// The recording has been stopped for analysis.
        case finished
    }

    public enum StopReason: String, Sendable, Hashable {
        case passedFinish
        case timeout
    }

    public enum Action: Sendable, Hashable {
        case none
        case startRecording
        case stopRecording(StopReason)
        /// Stop and throw the clip away: the athlete never ran.
        case discardRecording
    }

    public struct Configuration: Sendable, Hashable {
        /// Where along the lane an athlete counts as being at the start, in
        /// metres. Wide on purpose: the hip in a crouch sits behind the line.
        public var startZone: ClosedRange<Double> = -2.5...1.0
        /// How long the athlete has to hold still before Ready.
        public var stillFor: Double = 1.0
        /// Hip movement that still counts as holding still, in metres. Live
        /// pose is coarse, so this is generous.
        public var stillTolerance: Double = 0.12
        /// Movement beyond the set position that means the run has begun.
        public var goDistance: Double = 0.4
        public var finishDistance: Double = 20
        /// How long to keep recording after the hip passes the finish.
        public var stopAfterFinish: Double = 1.0
        /// Longest wait in Ready before the recording is thrown away.
        public var readyTimeout: Double = 30
        /// Longest run. Covers an athlete who is lost from view mid-run or
        /// who pulls up before the finish.
        public var runTimeout: Double = 8
        /// How long the athlete may go unseen in Ready before it is given up.
        public var lostAfter: Double = 1.5

        public init() {}
    }

    public var configuration: Configuration
    public private(set) var phase: Phase = .searching

    private var anchor: Double?
    private var anchorTime: Double = 0
    private var lastSeen: Double = 0
    private var readyTime: Double = 0
    private var runStartTime: Double = 0
    private var finishTime: Double?

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Back to watching for an athlete, for the next run.
    public mutating func reset() {
        phase = .searching
        anchor = nil
        finishTime = nil
    }

    /// Feed one live look at the athlete.
    /// - Parameters:
    ///   - time: seconds on any steadily running clock.
    ///   - along: hip position down the lane in metres, or nil if no athlete
    ///     was found in this look.
    public mutating func update(time: Double, along: Double?) -> Action {
        if along != nil {
            lastSeen = time
        }
        switch phase {
        case .searching, .settling:
            return watchForStillness(time: time, along: along)

        case .ready:
            if time - readyTime > configuration.readyTimeout {
                reset()
                return .discardRecording
            }
            guard let along, let anchor else {
                if time - lastSeen > configuration.lostAfter {
                    reset()
                    return .discardRecording
                }
                return .none
            }
            if along - anchor > configuration.goDistance {
                phase = .running
                runStartTime = time
                return .none
            }
            if along - anchor < -configuration.goDistance {
                // Walked back away from the line.
                reset()
                return .discardRecording
            }
            return .none

        case .running:
            if finishTime == nil, let along, along >= configuration.finishDistance {
                finishTime = time
            }
            if let finishTime, time - finishTime >= configuration.stopAfterFinish {
                phase = .finished
                return .stopRecording(.passedFinish)
            }
            if time - runStartTime > configuration.runTimeout {
                phase = .finished
                return .stopRecording(.timeout)
            }
            return .none

        case .finished:
            return .none
        }
    }

    private mutating func watchForStillness(time: Double, along: Double?) -> Action {
        guard let along, configuration.startZone.contains(along) else {
            phase = .searching
            anchor = nil
            return .none
        }
        guard let held = anchor, abs(along - held) <= configuration.stillTolerance else {
            // First sight of the athlete, or they moved: start the count again.
            anchor = along
            anchorTime = time
            phase = .settling
            return .none
        }
        if time - anchorTime >= configuration.stillFor {
            phase = .ready
            readyTime = time
            return .startRecording
        }
        phase = .settling
        return .none
    }
}
