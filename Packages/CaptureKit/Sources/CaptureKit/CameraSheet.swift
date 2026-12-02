import AVFoundation
import CoreMedia
import Foundation
import SprintCore

/// Everything worth knowing about one camera format, for the device sheet.
/// The plan's open questions about what each iPhone can record (4K at 120,
/// 1080p at 240, field of view, shortest shutter) are answered by reading
/// this on the phone itself.
public struct FormatDetail: Sendable, Hashable, Codable, Identifiable {
    public var camera: String
    public var width: Int
    public var height: Int
    public var minFrameRate: Double
    public var maxFrameRate: Double
    /// Horizontal field of view in degrees.
    public var fieldOfViewDegrees: Double
    public var isBinned: Bool
    /// Four-character pixel format, for example "420v" (8-bit) or "x420" (10-bit).
    public var pixelFormat: String
    public var isHDR: Bool
    /// Shortest and longest shutter, in seconds.
    public var minExposureSeconds: Double
    public var maxExposureSeconds: Double
    public var minISO: Double
    public var maxISO: Double

    public var id: String {
        "\(camera)-\(width)x\(height)-\(maxFrameRate)-\(pixelFormat)-\(fieldOfViewDegrees)-\(isBinned)"
    }

    /// The capture profile this format would serve, if any.
    public var profile: CaptureProfile? {
        if width == 3840, height == 2160, maxFrameRate >= 119.5 {
            return .detail
        }
        if width == 1920, height == 1080, maxFrameRate >= 239.5 {
            return .speed
        }
        if width == 1920, height == 1080, maxFrameRate >= 119.5 {
            return .basic
        }
        return nil
    }

    /// Distance back from the running line for 24 m of track to fill the frame.
    public var distanceFor24m: Double? {
        Framing.distanceNeeded(horizontalFieldOfViewDegrees: fieldOfViewDegrees)
    }
}

/// What this phone's back cameras can record, format by format.
public struct CameraSheet: Sendable, Codable {
    public var deviceModel: String
    public var systemVersion: String
    public var formats: [FormatDetail]

    /// Reads every back camera. Empty in the Simulator, which has none.
    public static func read() -> CameraSheet {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera],
            mediaType: .video,
            position: .back
        )
        var formats: [FormatDetail] = []
        for device in discovery.devices {
            let name = Self.name(for: device.deviceType)
            for format in device.formats {
                formats.append(format.detail(camera: name))
            }
        }
        return CameraSheet(
            deviceModel: DeviceInfo.modelIdentifier,
            systemVersion: DeviceInfo.systemVersion,
            formats: formats
        )
    }

    /// The formats that matter for this app: 1080p and 4K at 60 fps or more.
    public var relevant: [FormatDetail] {
        formats
            .filter { ($0.height == 1080 || $0.height == 2160) && $0.maxFrameRate >= 59.5 }
            .sorted {
                if $0.camera != $1.camera { return $0.camera < $1.camera }
                if $0.width != $1.width { return $0.width > $1.width }
                if $0.maxFrameRate != $1.maxFrameRate { return $0.maxFrameRate > $1.maxFrameRate }
                return $0.pixelFormat < $1.pixelFormat
            }
    }

    /// Plain text for sharing: one line per format, tab separated, so it
    /// pastes into a spreadsheet.
    public var text: String {
        var lines: [String] = []
        lines.append("Device\t\(deviceModel)")
        lines.append("iOS\t\(systemVersion)")
        lines.append("")
        lines.append("Camera\tWidth\tHeight\tMin fps\tMax fps\tFOV deg\tBinned\tPixel format\tHDR\tShortest shutter 1/s\tMax ISO\tDistance for 24 m\tProfile")
        for format in formats {
            let shortest = format.minExposureSeconds > 0 ? String(format: "%.0f", 1 / format.minExposureSeconds) : "-"
            let distance = format.distanceFor24m.map { String(format: "%.1f", $0) } ?? "-"
            lines.append([
                format.camera,
                "\(format.width)",
                "\(format.height)",
                String(format: "%.0f", format.minFrameRate),
                String(format: "%.0f", format.maxFrameRate),
                String(format: "%.1f", format.fieldOfViewDegrees),
                format.isBinned ? "yes" : "no",
                format.pixelFormat,
                format.isHDR ? "yes" : "no",
                shortest,
                String(format: "%.0f", format.maxISO),
                distance,
                format.profile?.title ?? ""
            ].joined(separator: "\t"))
        }
        return lines.joined(separator: "\n")
    }

    private static func name(for type: AVCaptureDevice.DeviceType) -> String {
        switch type {
        case .builtInWideAngleCamera: return "Main"
        case .builtInUltraWideCamera: return "Ultra Wide"
        case .builtInTelephotoCamera: return "Telephoto"
        default: return type.rawValue
        }
    }
}

extension AVCaptureDevice.Format {
    func detail(camera: String) -> FormatDetail {
        let dimensions = CMVideoFormatDescriptionGetDimensions(formatDescription)
        let ranges = videoSupportedFrameRateRanges
        return FormatDetail(
            camera: camera,
            width: Int(dimensions.width),
            height: Int(dimensions.height),
            minFrameRate: ranges.map { $0.minFrameRate }.min() ?? 0,
            maxFrameRate: ranges.map { $0.maxFrameRate }.max() ?? 0,
            fieldOfViewDegrees: Double(videoFieldOfView),
            isBinned: isVideoBinned,
            pixelFormat: Self.fourCharacterCode(CMFormatDescriptionGetMediaSubType(formatDescription)),
            isHDR: isVideoHDRSupported,
            minExposureSeconds: CMTimeGetSeconds(minExposureDuration),
            maxExposureSeconds: CMTimeGetSeconds(maxExposureDuration),
            minISO: Double(minISO),
            maxISO: Double(maxISO)
        )
    }

    static func fourCharacterCode(_ code: FourCharCode) -> String {
        let bytes = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        let printable = bytes.allSatisfy { $0 >= 0x20 && $0 < 0x7F }
        return printable ? String(decoding: bytes, as: UTF8.self) : String(code)
    }
}

/// Facts about the phone that are recorded beside a clip. Never used to
/// decide what the app offers: that comes from the camera formats.
public enum DeviceInfo {
    /// The hardware identifier, for example "iPhone18,2".
    public static var modelIdentifier: String {
        var info = utsname()
        uname(&info)
        return withUnsafePointer(to: &info.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) {
                String(cString: $0)
            }
        }
    }

    public static var systemVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }
}
