import AVFoundation
import CoreMedia
import Foundation
import SprintCore

/// What this phone's back wide camera can record. Read from the camera's
/// formats, never from the model name, so a new iPhone works without an app
/// update and an older one gets the best profile it can manage.
public struct DeviceCapabilities: Sendable {
    public let hasCamera: Bool
    public let formats: [CameraFormat]
    /// Best first.
    public let supportedProfiles: [CaptureProfile]
    public let defaultProfile: CaptureProfile

    public static func probe() -> DeviceCapabilities {
        guard let device = CameraController.backWideCamera() else {
            return DeviceCapabilities(
                hasCamera: false,
                formats: [],
                supportedProfiles: [],
                defaultProfile: .minimum
            )
        }
        let formats = device.formats.map { $0.cameraFormat }
        return DeviceCapabilities(
            hasCamera: true,
            formats: formats,
            supportedProfiles: ProfileSelector.supportedProfiles(from: formats),
            defaultProfile: ProfileSelector.defaultProfile(from: formats)
        )
    }
}

extension AVCaptureDevice.Format {
    var cameraFormat: CameraFormat {
        let dimensions = CMVideoFormatDescriptionGetDimensions(formatDescription)
        let maxRate = videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 0
        return CameraFormat(
            width: Int(dimensions.width),
            height: Int(dimensions.height),
            maxFrameRate: maxRate
        )
    }

    /// True for the 8-bit video-range format the pose models and the
    /// recorder expect.
    var isStandardVideoRange: Bool {
        CMFormatDescriptionGetMediaSubType(formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    }
}

public enum CaptureError: Error, Sendable {
    case noCamera
    case cannotAddInput
    case cannotAddOutput
    case profileNotSupported(CaptureProfile)
    case notConfigured
    case writerSetupFailed
    case notRecording
    case recordingFailed
}
