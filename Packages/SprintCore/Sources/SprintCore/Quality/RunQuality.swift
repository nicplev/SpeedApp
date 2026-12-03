import Foundation

/// Problems that travel with a run and are shown on its report. A flagged run
/// is never presented as precise.
public enum RunFlag: String, Sendable, Codable, Hashable, CaseIterable {
    case trackingGap
    case uncalibrated
    case singleLineCalibration
    case belowMinimumFrameRate
    case phoneMoved
    case framesDropped
    case framesRepeated
    case lowLight
    case implausibleSpeed
    case implausibleAcceleration
    case speedCurveMismatch

    /// Sentence-case text for the report.
    public var message: String {
        switch self {
        case .trackingGap:
            return "The hip track has a gap. Review the athlete and crossing frames before comparing times."
        case .uncalibrated:
            return "Uncalibrated: times only, distances approximate."
        case .singleLineCalibration:
            return "One row of markers: distances assume the athlete ran on the marker line."
        case .belowMinimumFrameRate:
            return "Recorded below 120 fps: contact and flight times are not reported."
        case .phoneMoved:
            return "The phone moved during the run."
        case .framesDropped:
            return "Some frames are missing from the recording."
        case .framesRepeated:
            return "Some frames were repeated in the recording."
        case .lowLight:
            return "Low light: the image may be blurred or noisy."
        case .implausibleSpeed:
            return "The speed curve goes above a plausible sprint speed. Check the calibration."
        case .implausibleAcceleration:
            return "The speed curve changes faster than is plausible. Check the tracking."
        case .speedCurveMismatch:
            return "The speed curve and the split time disagree."
        }
    }
}

/// The capture profiles the app can offer. Which ones a phone supports is
/// decided from its camera formats, never from its model name.
public enum CaptureProfile: String, Sendable, Codable, Hashable, CaseIterable {
    /// 4K at 120 fps. Default where available: best for angles and the foot.
    case detail
    /// 1080p at 240 fps. Best time resolution for contact and flight.
    case speed
    /// 1080p at 120 fps.
    case basic
    /// Anything slower. Times only.
    case minimum

    public var title: String {
        switch self {
        case .detail: return "Detail"
        case .speed: return "Speed"
        case .basic: return "Basic"
        case .minimum: return "Minimum"
        }
    }

    public var width: Int {
        self == .detail ? 3840 : 1920
    }

    public var height: Int {
        self == .detail ? 2160 : 1080
    }

    /// Target frames per second. `minimum` takes whatever the phone offers.
    public var frameRate: Double {
        switch self {
        case .detail, .basic: return 120
        case .speed: return 240
        case .minimum: return 60
        }
    }

    public var summary: String {
        switch self {
        case .detail: return "4K at 120 fps"
        case .speed: return "1080p at 240 fps"
        case .basic: return "1080p at 120 fps"
        case .minimum: return "Below 120 fps, times only"
        }
    }
}

/// One camera format, reduced to what profile selection needs.
public struct CameraFormat: Sendable, Hashable, Codable {
    public var width: Int
    public var height: Int
    public var maxFrameRate: Double

    public init(width: Int, height: Int, maxFrameRate: Double) {
        self.width = width
        self.height = height
        self.maxFrameRate = maxFrameRate
    }
}

public enum ProfileSelector {
    /// The profiles a camera supports, best first, from its list of formats.
    public static func supportedProfiles(from formats: [CameraFormat]) -> [CaptureProfile] {
        func has(width: Int, height: Int, frameRate: Double) -> Bool {
            formats.contains {
                $0.width == width && $0.height == height && $0.maxFrameRate >= frameRate - 0.5
            }
        }
        var profiles: [CaptureProfile] = []
        if has(width: 3840, height: 2160, frameRate: 120) {
            profiles.append(.detail)
        }
        if has(width: 1920, height: 1080, frameRate: 240) {
            profiles.append(.speed)
        }
        if has(width: 1920, height: 1080, frameRate: 120) {
            profiles.append(.basic)
        }
        if profiles.isEmpty {
            profiles.append(.minimum)
        }
        return profiles
    }

    /// The profile the app selects by default: accuracy first.
    public static func defaultProfile(from formats: [CameraFormat]) -> CaptureProfile {
        supportedProfiles(from: formats).first ?? .minimum
    }
}

/// How a run was actually recorded. Every metric decides from this whether it
/// can be reported.
public struct RunQuality: Sendable, Hashable, Codable {
    /// Achieved frames per second, from timestamps.
    public var frameRate: Double
    /// Image scale at the athlete, from the calibration.
    public var pixelsPerMetre: Double
    public var droppedFrames: Int
    public var repeatedFrames: Int
    public var keypoints: Set<KeypointName>
    public var calibration: CalibrationKind
    public var phoneMoved: Bool

    public init(
        frameRate: Double,
        pixelsPerMetre: Double,
        droppedFrames: Int = 0,
        repeatedFrames: Int = 0,
        keypoints: Set<KeypointName>,
        calibration: CalibrationKind,
        phoneMoved: Bool = false
    ) {
        self.frameRate = frameRate
        self.pixelsPerMetre = pixelsPerMetre
        self.droppedFrames = droppedFrames
        self.repeatedFrames = repeatedFrames
        self.keypoints = keypoints
        self.calibration = calibration
        self.phoneMoved = phoneMoved
    }

    public var flags: Set<RunFlag> {
        var flags: Set<RunFlag> = []
        if calibration == .none { flags.insert(.uncalibrated) }
        if calibration == .singleLine { flags.insert(.singleLineCalibration) }
        if frameRate < 119 { flags.insert(.belowMinimumFrameRate) }
        if phoneMoved { flags.insert(.phoneMoved) }
        if droppedFrames > 0 { flags.insert(.framesDropped) }
        if repeatedFrames > 0 { flags.insert(.framesRepeated) }
        return flags
    }
}

public enum Availability: Sendable, Hashable {
    case available
    case lowConfidence(reason: String)
    case unavailable(reason: String)

    public var isReported: Bool {
        if case .unavailable = self {
            return false
        }
        return true
    }
}

public protocol MetricRequirement {
    func availability(for run: RunQuality) -> Availability
}

/// The metric groups on the report, each with the recording quality it needs.
///
/// The thresholds are draft values from the build plan (estimates, to be
/// checked on Phase 0 clips), kept in one place so they are easy to change.
public enum MetricGroup: String, Sendable, Codable, Hashable, CaseIterable, MetricRequirement {
    case splitTimes
    case distances
    case contactAndFlight
    case jointAngles
    case ankleAndFoot

    /// Smallest image scale at which the foot is big enough to measure:
    /// about 35 pixels for a 26 cm foot.
    public static let footPixelsPerMetre = 135.0
    /// Smallest image scale for knee, hip and trunk angles: a thigh about
    /// 40 pixels long, taking a thigh as 0.45 m. This puts a full 20 m view
    /// at 1080p (about 80 px per metre) in low confidence and at 4K (about
    /// 160) in the clear, as the plan's table has it.
    public static let anglePixelsPerMetre = 89.0

    public func availability(for run: RunQuality) -> Availability {
        switch self {
        case .splitTimes:
            if run.frameRate < 59 {
                return .lowConfidence(reason: "Low frame rate: times are coarse.")
            }
            return .available

        case .distances:
            switch run.calibration {
            case .none:
                return .unavailable(reason: "Needs calibration.")
            case .singleLine:
                return .lowConfidence(reason: "One row of markers.")
            case .ground:
                return .available
            }

        case .contactAndFlight:
            let feet: Set<KeypointName> = [.leftAnkle, .rightAnkle]
            if !feet.isSubset(of: run.keypoints) {
                return .unavailable(reason: "Needs a pose model that finds the ankles.")
            }
            if run.frameRate < 119 {
                return .unavailable(reason: "Needs 120 fps or more.")
            }
            if run.frameRate < 239 {
                return .lowConfidence(reason: "At 120 fps each time is within about 8 ms.")
            }
            return .available

        case .jointAngles:
            let legs: Set<KeypointName> = [.leftHip, .rightHip, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle]
            if !legs.isSubset(of: run.keypoints) {
                return .unavailable(reason: "Needs a pose model that finds the hips, knees and ankles.")
            }
            if run.pixelsPerMetre < Self.anglePixelsPerMetre {
                return .lowConfidence(reason: "The athlete is small in the frame.")
            }
            return .available

        case .ankleAndFoot:
            let needed: Set<KeypointName> = [.leftHeel, .rightHeel, .leftBigToe, .rightBigToe]
            if !needed.isSubset(of: run.keypoints) {
                return .unavailable(reason: "Needs a pose model with heel and toe points.")
            }
            if run.pixelsPerMetre < Self.footPixelsPerMetre {
                return .unavailable(reason: "Needs 4K or Foot Focus.")
            }
            return .available
        }
    }
}
