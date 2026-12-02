import Foundation
import SprintCore

/// The facts about a recording that the video file cannot carry, saved as
/// `capture.json` beside it. With this file a clip can be analysed again on
/// any device, or on the Mac, exactly as it was on the phone that shot it.
public struct CaptureSidecar: Sendable, Codable {
    public static let fileName = "capture.json"

    public var formatVersion = 1
    public var recordedAt: Date
    public var deviceModel: String
    public var systemVersion: String

    public var profile: CaptureProfile
    public var width: Int
    public var height: Int
    /// Frames per second the camera was asked for.
    public var nominalFrameRate: Double
    /// Frames per second achieved, from the median gap between timestamps.
    public var achievedFrameRate: Double
    public var frameCount: Int
    public var durationSeconds: Double
    public var longestGapSeconds: Double

    public var sensorDroppedFrames: Int
    public var writerDroppedFrames: Int
    /// Frames missing according to the gaps between timestamps.
    public var timelineDroppedFrames: Int
    public var repeatedFrames: Int

    /// Horizontal field of view of the camera format, in degrees.
    public var fieldOfViewDegrees: Double
    public var isoAtStart: Double
    public var shutterSecondsAtStart: Double
    public var lowLight: Bool

    /// Phone attitude when recording started, in degrees. Nil without motion sensors.
    public var rollDegrees: Double?
    public var pitchDegrees: Double?
    /// True if the phone moved between the start and the end of the recording.
    public var phoneMoved: Bool?

    /// Free text from the coach: where the tripod stood, who ran, the light.
    public var note: String
    /// Distance from the tripod to the running line, if it was measured.
    public var cameraDistanceMetres: Double?

    /// Presentation timestamp of every frame, in seconds on the capture clock.
    public var timestamps: [Double]
    /// How much each frame differs from the one before it. Zero means a repeat.
    public var frameDifferences: [Double]

    public init(
        clip: RecordedClip,
        recordedAt: Date = Date(),
        rollDegrees: Double? = nil,
        pitchDegrees: Double? = nil,
        phoneMoved: Bool? = nil,
        note: String = "",
        cameraDistanceMetres: Double? = nil
    ) {
        let timeline = clip.timeline
        self.recordedAt = recordedAt
        self.deviceModel = DeviceInfo.modelIdentifier
        self.systemVersion = DeviceInfo.systemVersion
        self.profile = clip.profile
        self.width = clip.width
        self.height = clip.height
        self.nominalFrameRate = clip.nominalFrameRate
        self.achievedFrameRate = timeline.frameRate
        self.frameCount = timeline.frameCount
        self.durationSeconds = timeline.duration
        self.longestGapSeconds = timeline.longestGap
        self.sensorDroppedFrames = clip.sensorDroppedFrames
        self.writerDroppedFrames = clip.writerDroppedFrames
        self.timelineDroppedFrames = timeline.droppedFrames
        self.repeatedFrames = clip.repeatedFrames
        self.fieldOfViewDegrees = clip.fieldOfViewDegrees
        self.isoAtStart = clip.isoAtStart
        self.shutterSecondsAtStart = clip.shutterSecondsAtStart
        self.lowLight = clip.lowLight
        self.rollDegrees = rollDegrees
        self.pitchDegrees = pitchDegrees
        self.phoneMoved = phoneMoved
        self.note = note
        self.cameraDistanceMetres = cameraDistanceMetres
        self.timestamps = clip.timestamps
        self.frameDifferences = clip.frameDifferences
    }

    /// Every dropped frame the recording knows about, from any source.
    public var totalDroppedFrames: Int {
        max(timelineDroppedFrames, sensorDroppedFrames + writerDroppedFrames)
    }

    /// True when the clip recorded what was asked for: full frame rate, no
    /// drops, no repeats.
    public var isClean: Bool {
        totalDroppedFrames == 0 && repeatedFrames == 0 && achievedFrameRate >= nominalFrameRate - 1
    }

    public func write(toFolder folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }

    public static func read(fromFolder folder: URL) throws -> CaptureSidecar {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CaptureSidecar.self, from: Data(contentsOf: folder.appendingPathComponent(fileName)))
    }
}
