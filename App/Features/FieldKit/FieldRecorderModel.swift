import CaptureKit
import Foundation
import Observation
import SprintCore

/// One saved field clip: a folder holding `video.mov` and `capture.json`.
struct FieldClip: Identifiable {
    let folder: URL
    let sidecar: CaptureSidecar?
    let sizeBytes: Int64

    var id: String { folder.lastPathComponent }
    var name: String { folder.lastPathComponent }
    var videoURL: URL { folder.appendingPathComponent("video.mov") }
    var sidecarURL: URL { folder.appendingPathComponent(CaptureSidecar.fileName) }

    /// The files to hand to the share sheet: the video and, when it exists,
    /// the facts recorded beside it.
    var shareItems: [URL] {
        sidecar == nil ? [videoURL] : [videoURL, sidecarURL]
    }
}

/// Field clips live in the app's Documents folder, which the Files app and
/// Finder can see, so they can be copied to a Mac untouched. AirDrop and the
/// Photos app can re-encode a clip; a file copy cannot.
enum FieldClipStore {
    static func root() throws -> URL {
        let documents = try FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let root = documents.appendingPathComponent("FieldClips", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func newFolder(profile: CaptureProfile, date: Date = Date()) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "\(formatter.string(from: date))-\(profile.rawValue)"
        let folder = try root().appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Newest first.
    static func all() -> [FieldClip] {
        guard let root = try? root(),
              let folders = try? FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        return folders
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .map { folder in
                let video = folder.appendingPathComponent("video.mov")
                let size = (try? video.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return FieldClip(
                    folder: folder,
                    sidecar: try? CaptureSidecar.read(fromFolder: folder),
                    sizeBytes: Int64(size)
                )
            }
    }

    static func delete(_ clip: FieldClip) {
        try? FileManager.default.removeItem(at: clip.folder)
    }
}

/// Records clips with nothing else in the way: no calibration, no analysis.
/// This is the Phase 0 tool. The clips it saves decide the pose model, the
/// capture profile, the camera distance and every draft threshold.
///
/// Compiled, not yet run on a phone.
@MainActor
@Observable
final class FieldRecorderModel {
    let camera = CameraController()
    let stillness = StillnessMonitor()
    let capabilities = DeviceCapabilities.probe()

    var profile: CaptureProfile
    /// Kept between clips, so a whole set at one tripod position shares it.
    var note = ""
    var distanceText = ""

    var cameraAllowed = true
    var isRecording = false
    var isSaving = false
    var lastSummary: String?
    var errorMessage: String?
    var clips: [FieldClip] = []

    private var cameraIsOpen = false
    private var folder: URL?
    private var attitudeAtStart: StillnessMonitor.State?

    init() {
        profile = capabilities.defaultProfile
        clips = FieldClipStore.all()
    }

    var hasCamera: Bool {
        capabilities.hasCamera
    }

    var distanceNeeded: Double? {
        Framing.distanceNeeded(horizontalFieldOfViewDegrees: camera.fieldOfViewDegrees)
    }

    func refreshClips() {
        clips = FieldClipStore.all()
    }

    func open() async {
        guard hasCamera, !cameraIsOpen else {
            return
        }
        cameraAllowed = await CameraController.requestAccess()
        guard cameraAllowed else {
            return
        }
        do {
            try camera.configure(profile: profile)
            try camera.useShortShutter()
            camera.start()
            stillness.start()
            cameraIsOpen = true
            errorMessage = nil
        } catch {
            errorMessage = "The camera could not be set up for \(profile.summary)."
        }
    }

    func close() {
        guard cameraIsOpen, !isRecording else {
            return
        }
        camera.stop()
        stillness.stop()
        cameraIsOpen = false
    }

    func select(_ newProfile: CaptureProfile) {
        guard !isRecording, newProfile != profile else {
            return
        }
        profile = newProfile
        guard cameraIsOpen else {
            return
        }
        do {
            try camera.configure(profile: newProfile)
            // A new format starts with the camera's own exposure settings.
            try camera.useShortShutter()
            errorMessage = nil
        } catch {
            errorMessage = "The camera could not switch to \(newProfile.summary)."
        }
    }

    func start() {
        guard cameraIsOpen, !isRecording, !isSaving else {
            return
        }
        do {
            let newFolder = try FieldClipStore.newFolder(profile: profile)
            try camera.lockPicture()
            try camera.startRecording(to: newFolder.appendingPathComponent("video.mov"))
            // Mark the moment, so the sidecar can say whether the phone moved
            // during this clip.
            stillness.markCalibrated()
            attitudeAtStart = stillness.state
            folder = newFolder
            isRecording = true
            errorMessage = nil
            lastSummary = nil
        } catch {
            errorMessage = "Recording could not start."
        }
    }

    func stop() async {
        guard isRecording, let folder else {
            return
        }
        isRecording = false
        isSaving = true
        defer { isSaving = false }
        let motion = stillness.state
        do {
            let recorded = try await camera.stopRecording()
            let sidecar = CaptureSidecar(
                clip: recorded,
                rollDegrees: motion.isAvailable ? attitudeAtStart?.rollDegrees : nil,
                pitchDegrees: motion.isAvailable ? attitudeAtStart?.pitchDegrees : nil,
                phoneMoved: motion.isAvailable ? motion.movedSinceCalibration : nil,
                note: note,
                cameraDistanceMetres: Double(distanceText.replacingOccurrences(of: ",", with: "."))
            )
            try sidecar.write(toFolder: folder)
            lastSummary = Self.summary(of: sidecar)
        } catch {
            errorMessage = "The clip could not be saved."
        }
        // Let exposure and focus adapt again before the next clip.
        try? camera.useShortShutter()
        self.folder = nil
        refreshClips()
    }

    func delete(_ clip: FieldClip) {
        FieldClipStore.delete(clip)
        refreshClips()
    }

    static func summary(of sidecar: CaptureSidecar) -> String {
        var parts = [
            String(format: "%.1f s", sidecar.durationSeconds),
            "\(sidecar.frameCount) frames",
            String(format: "%.1f fps", sidecar.achievedFrameRate)
        ]
        if sidecar.totalDroppedFrames > 0 {
            parts.append("\(sidecar.totalDroppedFrames) dropped")
        }
        if sidecar.repeatedFrames > 0 {
            parts.append("\(sidecar.repeatedFrames) repeated")
        }
        if sidecar.isClean {
            parts.append("clean")
        }
        return parts.joined(separator: ", ")
    }
}
