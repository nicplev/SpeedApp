import CaptureKit
import SprintCore
import SwiftUI

/// Phase 0 tools: record plain clips, see what was actually captured, read
/// the camera's formats, and get it all off the phone.
struct FieldKitView: View {
    @State private var model = FieldRecorderModel()
    @State private var isRecorderOpen = false

    var body: some View {
        List {
            Section {
                TextField("Note: place, light, footwear", text: $model.note, axis: .vertical)
                    .lineLimit(1...3)
                LabeledContent("Tripod distance") {
                    TextField("metres", text: $model.distanceText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("For the next clips")
            } footer: {
                Text("Saved with every clip until you change it. Measure the distance from the tripod to the running line with a tape.")
            }

            Section {
                Button("Open Field Recorder", systemImage: "record.circle") {
                    isRecorderOpen = true
                }
                .disabled(!model.hasCamera)
                NavigationLink("Camera Formats") {
                    CameraSheetView()
                }
            } footer: {
                if model.hasCamera {
                    Text("Records without calibration or analysis. Each clip is saved with every frame's timestamp, the dropped and repeated frame counts, the lens field of view, the exposure and how level the phone was.")
                } else {
                    Text("This device has no camera, so the recorder is unavailable here.")
                }
            }

            Section {
                if model.clips.isEmpty {
                    Text("No clips yet")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.clips) { clip in
                        FieldClipRow(clip: clip)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            model.delete(model.clips[index])
                        }
                    }
                }
            } header: {
                Text("Clips")
            } footer: {
                Text("To copy clips to a Mac untouched, connect the iPhone and open it in Finder, or use the Files app: On My iPhone, Sprint Analysis, FieldClips. Copy the whole folder for each clip.")
            }
        }
        .navigationTitle("Field Recording")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $isRecorderOpen, onDismiss: model.refreshClips) {
            FieldRecorderView(model: model)
        }
        .onAppear {
            model.refreshClips()
        }
    }
}

private struct FieldClipRow: View {
    let clip: FieldClip

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(clip.name)
                    .font(.headline)
                    .monospacedDigit()
                if let sidecar = clip.sidecar {
                    Text("\(sidecar.profile.summary). \(FieldRecorderModel.summary(of: sidecar)).")
                        .font(.subheadline)
                        .foregroundStyle(sidecar.isClean ? Color.secondary : Color.orange)
                    if !sidecar.note.isEmpty {
                        Text(sidecar.note)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("No capture record beside this clip")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
                Text(ByteCountFormatter.string(fromByteCount: clip.sizeBytes, countStyle: .file))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            ShareLink(items: clip.shareItems) {
                Label("Share Clip", systemImage: "square.and.arrow.up")
                    .labelStyle(.iconOnly)
            }
        }
    }
}

/// The recorder itself: live picture, the checks that matter, one button.
private struct FieldRecorderView: View {
    @Bindable var model: FieldRecorderModel
    @Environment(\.dismiss) private var dismiss
    @State private var handle = PreviewHandle()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.cameraAllowed {
                CameraPreview(session: model.camera.session, device: model.camera.captureDevice, handle: handle)
                    .ignoresSafeArea()
            } else {
                ContentUnavailableView(
                    "Camera access is off",
                    systemImage: "video.slash",
                    description: Text("Allow the camera for Sprint Analysis in Settings.")
                )
            }
        }
        .overlay(alignment: .topLeading) {
            status
                .padding(.leading)
                .padding(.top, 8)
        }
        .overlay(alignment: .bottom) {
            controls
                .padding(.horizontal)
                .padding(.bottom, 8)
        }
        .orientation(OrientationLock.capture)
        .task {
            await model.open()
        }
        .onDisappear {
            model.close()
        }
    }

    private var status: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let motion = model.stillness.state
            let snapshot = model.camera.snapshot()
            VStack(alignment: .leading, spacing: 6) {
                Text("\(model.profile.title): \(model.profile.summary)")
                    .font(.subheadline.weight(.semibold))
                if let distance = model.distanceNeeded {
                    Text(String(format: "This lens holds 24 m from about %.1f m back", distance))
                        .font(.subheadline)
                }
                FieldStatusLine(
                    ok: motion.isLevel,
                    text: motion.isLevel
                        ? "Phone is level"
                        : String(format: "Level the phone: roll %.1f°, tilt %.1f°", motion.rollDegrees, motion.pitchDegrees)
                )
                FieldStatusLine(
                    ok: snapshot.exposureOffset > -1,
                    text: snapshot.exposureOffset > -1
                        ? "Enough light for the short shutter"
                        : "Low light: the picture may be dark or noisy"
                )
                if snapshot.isRecording {
                    Text("Recording: \(snapshot.framesRecorded) frames, \(snapshot.sensorDroppedFrames) dropped")
                        .font(.subheadline)
                        .monospacedDigit()
                } else if model.isSaving {
                    Text("Saving the clip")
                        .font(.subheadline)
                } else if let summary = model.lastSummary {
                    Text("Last clip: \(summary)")
                        .font(.subheadline)
                }
                if let message = model.errorMessage {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
            }
            .padding(12)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
            .frame(maxWidth: 400, alignment: .leading)
        }
    }

    private var controls: some View {
        GlassEffectContainer {
            HStack(spacing: 10) {
                Button("Close", systemImage: "xmark") {
                    dismiss()
                }
                .labelStyle(.iconOnly)
                .disabled(model.isRecording || model.isSaving)

                Menu {
                    ForEach(model.capabilities.supportedProfiles, id: \.self) { profile in
                        Button("\(profile.title): \(profile.summary)") {
                            model.select(profile)
                        }
                    }
                } label: {
                    Label(model.profile.title, systemImage: "camera.aperture")
                }
                .disabled(model.isRecording || model.isSaving)

                Spacer()

                if model.isRecording {
                    Button("Stop", systemImage: "stop.fill") {
                        Task {
                            await model.stop()
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.red)
                } else {
                    Button("Record", systemImage: "record.circle") {
                        model.start()
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(model.isSaving || !model.cameraAllowed)
                }
            }
            .buttonStyle(.glass)
        }
    }
}

private struct FieldStatusLine: View {
    let ok: Bool
    let text: String

    var body: some View {
        Label(text, systemImage: ok ? "checkmark.circle" : "exclamationmark.triangle")
            .font(.subheadline)
            .foregroundStyle(ok ? Color.primary : Color.orange)
    }
}

/// What this phone's back cameras can record. Answers the plan's open
/// questions about 4K at 120, 1080p at 240, field of view and shutter by
/// reading them off the device.
struct CameraSheetView: View {
    @State private var sheet = CameraSheet.read()
    @State private var showsEveryFormat = false

    var body: some View {
        List {
            Section {
                LabeledContent("Device", value: sheet.deviceModel)
                LabeledContent("iOS", value: sheet.systemVersion)
                LabeledContent("Formats", value: "\(sheet.formats.count)")
            }

            if sheet.formats.isEmpty {
                Section {
                    Text("This device reports no back camera. Open this screen on the iPhone.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Toggle("Show Every Format", isOn: $showsEveryFormat)
                } footer: {
                    Text("Off shows 1080p and 4K at 60 fps or more, which is what this app can use.")
                }

                Section("Formats") {
                    ForEach(showsEveryFormat ? sheet.formats : sheet.relevant) { format in
                        FormatRow(format: format)
                    }
                }
            }
        }
        .navigationTitle("Camera Formats")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: sheet.text) {
                    Label("Share Formats", systemImage: "square.and.arrow.up")
                }
                .disabled(sheet.formats.isEmpty)
            }
        }
    }
}

private struct FormatRow: View {
    let format: FormatDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("\(format.camera): \(format.width) × \(format.height) at \(Int(format.maxFrameRate.rounded())) fps")
                    .font(.headline)
                    .monospacedDigit()
                Spacer()
                if let profile = format.profile {
                    Text(profile.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                }
            }
            Text(details)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var details: String {
        var parts = [String(format: "%.1f° wide", format.fieldOfViewDegrees)]
        if let distance = format.distanceFor24m {
            parts.append(String(format: "24 m from %.1f m back", distance))
        }
        parts.append(format.pixelFormat)
        if format.isBinned {
            parts.append("binned")
        }
        if format.isHDR {
            parts.append("HDR")
        }
        if format.minExposureSeconds > 0 {
            parts.append(String(format: "shutter to 1/%.0f s", 1 / format.minExposureSeconds))
        }
        return parts.joined(separator: ", ")
    }
}
