import CoreMotion
import Foundation

/// Watches the phone's motion sensors while it sits on the tripod.
///
/// Two jobs. Before the run it says whether the phone is level, which the
/// ground calibration relies on. After calibration it notices if the phone is
/// bumped: a bumped phone silently invalidates the calibration, so the app
/// asks for a new one instead of reusing the old.
///
/// The thresholds are draft values to tune on a real tripod outdoors, where
/// wind can shake the phone.
public final class StillnessMonitor: @unchecked Sendable {
    public struct State: Sendable, Equatable {
        /// Rotation about the lens axis, in degrees. Zero is level.
        public var rollDegrees: Double = 0
        /// Tilt up or down, in degrees. Zero is level.
        public var pitchDegrees: Double = 0
        public var isStill = false
        /// True if the phone has moved since `markCalibrated()` was called.
        public var movedSinceCalibration = false
        public var isAvailable = false

        public var isLevel: Bool {
            abs(rollDegrees) <= StillnessMonitor.maximumRoll && abs(pitchDegrees) <= StillnessMonitor.maximumPitch
        }
    }

    /// Largest roll that still counts as level, in degrees.
    public static let maximumRoll = 1.0
    /// Largest pitch that still counts as level, in degrees. In the reference
    /// scene a 3 degree pitch shifts the hip by about 3 cm at the ends of the
    /// 20 m, so this is kept tighter than that.
    public static let maximumPitch = 2.0
    /// Rotation rate above this counts as movement, in radians per second.
    public static let rotationThreshold = 0.05
    /// Acceleration above this counts as movement, in g.
    public static let accelerationThreshold = 0.03

    private let manager = CMMotionManager()
    private let queue = OperationQueue()
    private let lock = NSLock()
    private var current = State()

    public init() {
        queue.maxConcurrentOperationCount = 1
    }

    public var state: State {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    public func start() {
        guard manager.isDeviceMotionAvailable else {
            return
        }
        manager.deviceMotionUpdateInterval = 1.0 / 50.0
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let self, let motion else {
                return
            }
            self.update(with: motion)
        }
    }

    public func stop() {
        manager.stopDeviceMotionUpdates()
    }

    /// Call when a calibration is accepted. From here on, any movement is
    /// remembered until the next calibration.
    public func markCalibrated() {
        lock.lock()
        current.movedSinceCalibration = false
        lock.unlock()
    }

    private func update(with motion: CMDeviceMotion) {
        let gravity = motion.gravity
        // In landscape the phone's x axis points up or down, y runs along the
        // horizon and z comes out of the screen.
        let roll = atan2(gravity.y, abs(gravity.x)) * 180 / Double.pi
        let pitch = asin(max(-1, min(1, gravity.z))) * 180 / Double.pi

        let rotation = motion.rotationRate
        let rotationSize = (rotation.x * rotation.x + rotation.y * rotation.y + rotation.z * rotation.z).squareRoot()
        let push = motion.userAcceleration
        let pushSize = (push.x * push.x + push.y * push.y + push.z * push.z).squareRoot()
        let still = rotationSize < Self.rotationThreshold && pushSize < Self.accelerationThreshold

        lock.lock()
        current.rollDegrees = roll
        current.pitchDegrees = pitch
        current.isStill = still
        current.isAvailable = true
        if !still {
            current.movedSinceCalibration = true
        }
        lock.unlock()
    }
}
