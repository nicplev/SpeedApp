import CaptureKit
import SprintCore
import SwiftData
import SwiftUI

/// Entry point for a test: who is running and how to record it. The camera
/// screens open full screen over this, because they are landscape and the
/// rest of the app is portrait.
struct NewTestView: View {
    @State private var model = CaptureModel()
    @Query(sort: \Athlete.name) private var athletes: [Athlete]

    var body: some View {
        SetupForm(model: model, athletes: athletes)
            .navigationTitle("New Test")
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(isPresented: isInSession) {
                CaptureFlow(model: model)
            }
    }

    private var isInSession: Binding<Bool> {
        Binding(
            get: { model.stage != .setup },
            set: { presented in
                if !presented {
                    model.finish()
                }
            }
        )
    }
}

private struct SetupForm: View {
    @Bindable var model: CaptureModel
    let athletes: [Athlete]

    var body: some View {
        Form {
            Section("Athlete") {
                Picker("Athlete", selection: $model.athlete) {
                    Text("Guest").tag(Athlete?.none)
                    ForEach(athletes) { athlete in
                        Text(athlete.name).tag(Athlete?.some(athlete))
                    }
                }
            }

            Section {
                if model.isDemo {
                    Label("No camera on this device", systemImage: "video.slash")
                    Text("The test runs on a drawn demo scene instead, so every screen can be tried. Demo times are not measurements.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Capture profile", selection: $model.profile) {
                        ForEach(model.capabilities.supportedProfiles, id: \.self) { profile in
                            Text("\(profile.title): \(profile.summary)").tag(profile)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            } header: {
                Text("Capture profile")
            } footer: {
                if !model.isDemo {
                    Text("Detail is best for joint angles and the foot. Speed gives finer contact and flight times. Only the profiles this iPhone can record are listed.")
                }
            }

            Section {
                LabeledContent("Test", value: "20 m acceleration")
                Picker("Surface", selection: $model.laneWidth) {
                    Text("Track, 1.22 m lane").tag(CalibrationLayout.trackLaneWidth)
                    Text("Grass, 1.2 m lane").tag(CalibrationLayout.grassLaneWidth)
                }
            } header: {
                Text("Setup")
            } footer: {
                Text("Put flat markers at 0, 5, 10, 15 and 20 m on the near lane line, and at 0, 10 and 20 m on the far lane line. The athlete runs between the two lines. Mount the phone in landscape with its USB port on the right, level, facing the 10 m mark.")
            }

            Section {
                Button(model.isDemo ? "Continue with Demo Scene" : "Continue to Calibration") {
                    model.stage = .calibrate
                }
            }
        }
    }
}

/// The full-screen part of a test: calibrate, run, analyse, result.
private struct CaptureFlow: View {
    @Bindable var model: CaptureModel

    var body: some View {
        NavigationStack {
            Group {
                switch model.stage {
                case .setup:
                    Color.clear
                case .calibrate:
                    CalibrateView(model: model)
                case .run:
                    RunView(model: model)
                case .processing:
                    ProcessingView(progress: model.progress)
                case .result:
                    ResultView(model: model)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(isCameraStage ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        model.finish()
                    }
                }
            }
        }
        .orientation(isCameraStage ? OrientationLock.capture : .portrait)
        .onDisappear {
            if !model.isRecording {
                model.closeCamera()
            }
        }
    }

    private var isCameraStage: Bool {
        model.stage == .calibrate || model.stage == .run
    }

    private var title: String {
        switch model.stage {
        case .setup: return ""
        case .calibrate: return "Calibrate"
        case .run: return "Run"
        case .processing: return "Analysing"
        case .result: return "Result"
        }
    }
}

/// The coach taps each marker on a frozen frame. The frame is at full
/// recorded resolution and can be pinched into, so a marker can be placed to
/// the pixel; on the live preview a fingertip covers several centimetres of
/// track.
struct CalibrateView: View {
    @Bindable var model: CaptureModel
    @State private var resetToken = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let still = model.calibrationStill {
                ZoomableImage(
                    image: still,
                    markers: markers,
                    resetToken: resetToken,
                    onTap: { model.addMark(atPixel: $0) }
                )
                .ignoresSafeArea()
            } else if model.isTakingStill {
                ProgressView("Taking a picture to calibrate on")
                    .tint(.white)
                    .foregroundStyle(.white)
            } else if !model.cameraAllowed {
                ContentUnavailableView(
                    "Camera access is off",
                    systemImage: "video.slash",
                    description: Text("Allow the camera for Sprint Analysis in Settings.")
                )
            } else {
                ContentUnavailableView(
                    "No picture yet",
                    systemImage: "camera",
                    description: Text(model.errorMessage ?? "Take a picture to calibrate on.")
                )
            }
        }
        .overlay(alignment: .top) {
            prompt
                .padding(.top, 8)
        }
        .overlay(alignment: .bottom) {
            controls
                .padding(.horizontal)
                .padding(.bottom, 8)
        }
        .task {
            if model.calibrationStill == nil {
                await model.takeStill()
            }
        }
    }

    private var markers: [ImageMarker] {
        zip(model.marks, model.targets).map { mark, target in
            ImageMarker(
                pixel: CGPoint(x: mark.pixel.x, y: mark.pixel.y),
                color: mark.line == .near ? .systemYellow : .systemCyan,
                label: target.shortLabel
            )
        }
    }

    private var prompt: some View {
        VStack(spacing: 4) {
            // A fitted calibration is shown as soon as there is one, which
            // includes a near-row-only fit made before the far row is tapped.
            if let check = model.calibrationCheck {
                CalibrationVerdict(check: check, kind: model.calibration?.kind ?? .none)
            } else if let target = model.nextTarget {
                Text(target.prompt)
                    .font(.headline)
                Text("\(model.marks.count) of \(model.targets.count) markers. Pinch to zoom in before you tap.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let message = model.errorMessage, model.calibrationStill != nil {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.red)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .frame(maxWidth: 520)
    }

    private var controls: some View {
        GlassEffectContainer {
            HStack(spacing: 10) {
                Button("Close", systemImage: "xmark") {
                    model.finish()
                }
                .labelStyle(.iconOnly)

                Button("Retake Picture", systemImage: "camera.rotate") {
                    Task {
                        await model.takeStill()
                        resetToken += 1
                    }
                }
                .labelStyle(.iconOnly)
                .disabled(model.isTakingStill)

                Button("Undo", systemImage: "arrow.uturn.backward") {
                    model.undoMark()
                }
                .labelStyle(.iconOnly)
                .disabled(model.marks.isEmpty)

                Button("Show Whole Picture", systemImage: "arrow.down.right.and.arrow.up.left") {
                    resetToken += 1
                }
                .labelStyle(.iconOnly)

                Spacer(minLength: 8)

                // One pixel at a time, for the final touch on the last marker.
                HStack(spacing: 4) {
                    NudgeButton(title: "Nudge Left", systemImage: "arrow.left") { model.nudgeLastMark(dx: -1, dy: 0) }
                    NudgeButton(title: "Nudge Up", systemImage: "arrow.up") { model.nudgeLastMark(dx: 0, dy: -1) }
                    NudgeButton(title: "Nudge Down", systemImage: "arrow.down") { model.nudgeLastMark(dx: 0, dy: 1) }
                    NudgeButton(title: "Nudge Right", systemImage: "arrow.right") { model.nudgeLastMark(dx: 1, dy: 0) }
                }
                .disabled(model.marks.isEmpty)

                Spacer(minLength: 8)

                if model.canUseNearRowOnly && model.calibration == nil {
                    Button("Near Row Only") {
                        model.fitCalibration()
                    }
                }

                Button("Use Calibration") {
                    model.acceptCalibration()
                }
                .buttonStyle(.glassProminent)
                .disabled(model.calibration == nil)
            }
            .buttonStyle(.glass)
        }
    }
}

private struct NudgeButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(title, systemImage: systemImage, action: action)
            .labelStyle(.iconOnly)
            .buttonRepeatBehavior(.enabled)
    }
}

private struct CalibrationVerdict: View {
    let check: CalibrationCheck
    let kind: CalibrationKind

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch check.verdict {
            case .good:
                Label("Calibration looks good", systemImage: "checkmark.circle")
                    .font(.headline)
                    .foregroundStyle(.green)
                Text("Largest marker error \(Format.centimetres(check.maxResidual)).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case .unchecked:
                Label("Calibration cannot check itself", systemImage: "questionmark.circle")
                    .font(.headline)
                Text("Add more markers so the fit can be checked.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case .retap(let index):
                Label("One marker looks out of place", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text("Marker \(index + 1) is \(Format.centimetres(check.maxResidual)) from where the others put it. Undo and tap it again.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if kind == .singleLine {
                Text("One row of markers: distances assume the athlete runs on the marker line.")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }
        }
    }
}

/// Live picture with the checks that matter before a run, and the record
/// control. Recording is armed by hand for now; the timing start always comes
/// from the athlete's hip, never from this button.
struct RunView: View {
    @Bindable var model: CaptureModel
    @State private var handle = PreviewHandle()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.isDemo {
                if let still = model.calibrationStill {
                    Image(decorative: still, scale: 1)
                        .resizable()
                        .scaledToFit()
                }
            } else {
                CameraPreview(session: model.camera.session, device: model.camera.captureDevice, handle: handle)
            }
        }
        .ignoresSafeArea()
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
        .task {
            await model.openCamera()
        }
    }

    private var status: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            VStack(alignment: .leading, spacing: 6) {
                if model.isDemo {
                    StatusLine(ok: true, text: "Demo scene: no camera on this device")
                } else {
                    let motion = model.stillness.state
                    let snapshot = model.camera.snapshot()
                    StatusLine(
                        ok: motion.isLevel,
                        text: motion.isLevel
                            ? "Phone is level"
                            : String(format: "Level the phone: roll %.1f°, tilt %.1f°", motion.rollDegrees, motion.pitchDegrees)
                    )
                    StatusLine(
                        ok: !motion.movedSinceCalibration,
                        text: motion.movedSinceCalibration
                            ? "The phone has moved since calibration"
                            : "Phone has not moved since calibration"
                    )
                    StatusLine(
                        ok: snapshot.exposureOffset > -1,
                        text: snapshot.exposureOffset > -1
                            ? "Enough light for the short shutter"
                            : "Low light: the picture may be dark or noisy"
                    )
                    if snapshot.isRecording {
                        Text("Recording: \(snapshot.framesRecorded) frames, \(snapshot.sensorDroppedFrames) dropped")
                            .font(.subheadline)
                            .monospacedDigit()
                    }
                }
                if let message = model.errorMessage {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
            }
            .padding(12)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
            .frame(maxWidth: 380, alignment: .leading)
        }
    }

    private var controls: some View {
        GlassEffectContainer {
            HStack(spacing: 10) {
                Button("Close", systemImage: "xmark") {
                    model.finish()
                }
                .labelStyle(.iconOnly)
                .disabled(model.isRecording)

                Button("Recalibrate") {
                    model.clearMarks()
                    model.calibrationStill = nil
                    model.stage = .calibrate
                }
                .disabled(model.isRecording)

                Spacer()

                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
                    .frame(maxWidth: 320)

                Spacer()

                if model.isDemo {
                    Button("Run Demo Sprint") {
                        Task {
                            await model.runDemo()
                        }
                    }
                    .buttonStyle(.glassProminent)
                } else if model.isRecording {
                    Button("Stop and Analyse") {
                        Task {
                            await model.stopAndAnalyse()
                        }
                    }
                    .buttonStyle(.glassProminent)
                } else {
                    Button("Record") {
                        model.startRecording()
                    }
                    .buttonStyle(.glassProminent)
                }
            }
            .buttonStyle(.glass)
        }
    }

    private var hint: String {
        if model.isDemo {
            return "The demo runs a model sprint through the same timing code."
        }
        return "Record once the athlete is still at the start. Time starts from their first movement, not from this button."
    }
}

private struct StatusLine: View {
    let ok: Bool
    let text: String

    var body: some View {
        Label(text, systemImage: ok ? "checkmark.circle" : "exclamationmark.triangle")
            .font(.subheadline)
            .foregroundStyle(ok ? Color.primary : Color.orange)
    }
}

private struct ProcessingView: View {
    let progress: Double

    var body: some View {
        VStack(spacing: 16) {
            ProgressView(value: progress)
                .padding(.horizontal, 40)
            Text("Tracking the athlete on this iPhone")
                .font(.headline)
            Text("Nothing leaves the device.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
