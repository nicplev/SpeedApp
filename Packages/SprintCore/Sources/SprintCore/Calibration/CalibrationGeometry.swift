import Foundation

/// The capture uses a fixed landscape sensor orientation and an unstabilised wide lens.
public struct CalibrationGeometry: Codable, Equatable, Sendable {
    public let profile: CaptureProfile
    public let laneWidth: Double
    public let cameraID: String
    public let width: Int
    public let height: Int
    public let fieldOfView: Double
    public let zoom: Double

    public init(profile: CaptureProfile, laneWidth: Double, cameraID: String, width: Int, height: Int,
                fieldOfView: Double, zoom: Double) {
        self.profile = profile
        self.laneWidth = laneWidth
        self.cameraID = cameraID
        self.width = width
        self.height = height
        self.fieldOfView = fieldOfView
        self.zoom = zoom
    }
}
