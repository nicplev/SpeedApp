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
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Form {
            if model.calibration != nil {
                Section {
                    if model.canReuseCalibration {
                        Button("Start with Last Calibration", systemImage: "scope") {
                            model.beginWithLastCalibration()
                        }
                    } else {
                        Label("The camera setup needs a fresh calibration.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                } footer: {
                    if model.canReuseCalibration, let time = model.calibratedAt {
                        Text("Calibrated at \(time.formatted(date: .omitted, time: .shortened)). The phone has not moved since, so the same markers still apply.")
                    }
                }
            }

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
                    Text("Detail records more pixels per metre. Speed records more frames per second. Only the profiles this iPhone can record are listed.")
                }
            }

            Section {
                LabeledContent("Test", value: "20 m acceleration")
                Picker("Lane", selection: $model.laneWidth) {
                    Text("Track, 1.22 m lane").tag(CalibrationLayout.trackLaneWidth)
                    Text("Grass, 1.2 m lane").tag(CalibrationLayout.grassLaneWidth)
                }
            } header: {
                Text("Setup")
            } footer: {
                Text("Put flat markers at 0, 5, 10, 15 and 20 m on the near lane line, and at 0, 10 and 20 m on the far lane line. The athlete runs between the two lines. Mount the phone in landscape with its USB port on the right, level, facing the 10 m mark.")
            }
            .onChange(of: model.laneWidth) { _, width in
                // The lane says what the surface is; it can still be changed below.
                model.conditions.surface = width == CalibrationLayout.grassLaneWidth ? .grass : .track
            }

            Section {
                ConditionsPickers(conditions: $model.conditions)
            } header: {
                Text("Conditions")
            } footer: {
                Text("Optional, and saved with every run of this test. \(RunContextText.comparisonRule)")
            }

            Section {
                Button(model.isDemo ? "Continue with Demo Scene" : "Continue to Calibration") {
                    model.clearMarks()
                    model.calibrationStill = nil
                    model.stage = .calibrate
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // The motion sensors cannot be watched from the background, so
            // a calibration is not trusted across a trip there.
            if phase == .background {
                model.invalidateCalibration()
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
                    .disabled(model.stage == .processing)
                }
            }
        }
        .interactiveDismissDisabled(model.stage == .processing)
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
        Group {
            if model.calibrationStill == nil, !model.isDemo, model.cameraAllowed {
                // Aim first, on the live picture. Nothing is frozen until
                // the coach says the framing is right.
                AimView(model: model)
            } else {
                tapping
            }
        }
        .task {
            if model.isDemo {
                if model.calibrationStill == nil {
                    await model.takeStill()
                }
            } else {
                await model.openCamera()
            }
        }
    }

    private var tapping: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let still = model.calibrationStill {
                ZoomableImage(
                    image: still,
                    markers: markers,
                    lines: model.splitLines.map {
                        ImageLine(from: CGPoint(x: $0.from.x, y: $0.from.y), to: CGPoint(x: $0.to.x, y: $0.to.y))
                    },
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
                    description: Text("Allow the camera for Baseline in Settings.")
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
                if let framing = model.framing {
                    ForEach(framing.issues, id: \.self) { issue in
                        Text(issue.message)
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    }
                }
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
                    if model.isDemo {
                        Task {
                            await model.takeStill()
                            resetToken += 1
                        }
                    } else {
                        // Back to the live picture to aim again.
                        model.retakeStill()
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
                .disabled(model.calibrationCheck?.verdict != .good)
            }
            .buttonStyle(.glass)
        }
    }
}

/// The live picture, for aiming and levelling the phone before anything is
/// frozen. The markers are tapped on a still, because a still can be pinched
/// into; but the still is only taken when the coach presses the button.
private struct AimView: View {
    @Bindable var model: CaptureModel
    @State private var handle = PreviewHandle()

    var body: some View {
        ZStack {
            Color.black
            CameraPreview(session: model.camera.session, device: model.camera.captureDevice, handle: handle)
            // A centre line to put on the 10 m marker.
            Rectangle()
                .fill(.white.opacity(0.45))
                .frame(width: 1)
                .accessibilityHidden(true)
        }
        .ignoresSafeArea()
        .overlay(alignment: .topLeading) {
            guidance
                .padding(.leading)
                .padding(.top, 8)
        }
        .overlay(alignment: .bottom) {
            GlassEffectContainer {
                HStack(spacing: 10) {
                    Button("Close", systemImage: "xmark") {
                        model.finish()
                    }
                    .labelStyle(.iconOnly)

                    Spacer()

                    Button("Freeze Picture", systemImage: "camera") {
                        Task {
                            await model.takeStill()
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(model.isTakingStill)
                }
                .buttonStyle(.glass)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    private var guidance: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let motion = model.stillness.state
            VStack(alignment: .leading, spacing: 6) {
                Text("Aim the phone, then freeze the picture")
                    .font(.headline)
                Text("Put the centre line on the 10 m marker, with the 0 m and 20 m markers both in the picture.")
                    .font(.subheadline)
                if let distance = model.distanceNeeded {
                    Text(String(format: "This lens holds 24 m from about %.1f m back.", distance))
                        .font(.subheadline)
                }
                if motion.isAvailable {
                    StatusLine(
                        ok: motion.isLevel,
                        text: motion.isLevel
                            ? "Phone is level"
                            : String(format: "Level the phone: roll %.1f°, tilt %.1f°", motion.rollDegrees, motion.pitchDegrees)
                    )
                }
                if let message = model.errorMessage {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
            }
            .padding(12)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
            .frame(maxWidth: 420, alignment: .leading)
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

/// Live picture with the checks that matter before a run. The app watches
/// the athlete and starts and stops the recording itself; the Record button
/// is always there as well. Either way the timing start comes from the
/// athlete's hip in the saved clip, never from a button or from the live look.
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
            LaneOverlay(model: model, handle: handle)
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
        .sensoryFeedback(.success, trigger: model.monitor.phase == .ready)
        .sensoryFeedback(.impact, trigger: model.monitor.phase == .finished)
        .task {
            await model.openCamera()
            model.startWatching()
        }
        .onDisappear {
            model.stopWatching()
        }
    }

    private var status: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            VStack(alignment: .leading, spacing: 6) {
                PhaseLine(phase: model.monitor.phase, isAutomatic: model.isAutomatic, isRecording: model.isRecording)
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
                        Text("\(snapshot.framesRecorded) frames, \(snapshot.sensorDroppedFrames) dropped")
                            .font(.subheadline)
                            .monospacedDigit()
                    }
                }
                if let framing = model.framing {
                    ForEach(framing.issues, id: \.self) { issue in
                        StatusLine(ok: false, text: issue.message)
                    }
                }
                if let notice = model.notice {
                    Text(notice)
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
                    model.finish()
                }
                .labelStyle(.iconOnly)

                Button("Recalibrate") {
                    model.clearMarks()
                    model.calibrationStill = nil
                    model.stage = .calibrate
                }
                .disabled(model.isRecording)

                Toggle("Automatic", systemImage: "figure.run", isOn: $model.isAutomatic)
                    .toggleStyle(.button)
                    .disabled(model.isRecording)

                Spacer()

                if model.isDemo {
                    Button("Run Demo Sprint") {
                        model.runDemo()
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(model.monitor.phase != .searching)
                } else if model.isRecording {
                    Button("Stop and Analyse") {
                        Task {
                            await model.stopAndAnalyse()
                        }
                    }
                    .buttonStyle(.glassProminent)
                } else {
                    Button("Record") {
                        model.recordByHand()
                    }
                    .buttonStyle(.glassProminent)
                }
            }
            .buttonStyle(.glass)
        }
    }
}

/// The one line that says what the app is waiting for.
private struct PhaseLine: View {
    let phase: RunMonitor.Phase
    let isAutomatic: Bool
    let isRecording: Bool

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.headline)
            .foregroundStyle(color)
            .accessibilityAddTraits(.updatesFrequently)
    }

    private var text: String {
        if !isAutomatic {
            return isRecording ? "Recording" : "Press Record when the athlete is set"
        }
        switch phase {
        case .searching: return isRecording ? "Recording" : "Waiting for the athlete at the start"
        case .settling: return "Hold still"
        case .ready: return "Ready. Recording"
        case .running: return "Running"
        case .finished: return "Finished"
        }
    }

    private var symbol: String {
        if !isAutomatic {
            return isRecording ? "record.circle.fill" : "hand.tap"
        }
        switch phase {
        case .searching: return isRecording ? "record.circle.fill" : "figure.stand"
        case .settling: return "hourglass"
        case .ready: return "checkmark.circle.fill"
        case .running: return "figure.run"
        case .finished: return "flag.checkered"
        }
    }

    private var color: Color {
        switch phase {
        case .ready where isAutomatic: return .green
        case .running where isAutomatic: return .blue
        default: return isRecording ? .red : .primary
        }
    }
}

/// The fitted split lines and the live hip position, drawn over the picture.
/// If the lines sit on the markers, the calibration is right; if the dot
/// sits on the athlete, the live look is following them.
private struct LaneOverlay: View {
    let model: CaptureModel
    let handle: PreviewHandle

    var body: some View {
        let lines = model.splitLines
        let hip = model.liveHip
        let imageSize = CGSize(width: model.imageWidth, height: model.imageHeight)
        let isDemo = model.isDemo
        Canvas { context, size in
            guard imageSize.width > 0, imageSize.height > 0 else {
                return
            }
            // In the demo the picture is aspect-fitted by SwiftUI; with a
            // camera the preview layer does the conversion, since it knows
            // exactly how the frame is laid out.
            let fit = min(size.width / imageSize.width, size.height / imageSize.height)
            let origin = CGPoint(
                x: (size.width - imageSize.width * fit) / 2,
                y: (size.height - imageSize.height * fit) / 2
            )
            func point(_ pixel: Point2D) -> CGPoint? {
                if isDemo {
                    return CGPoint(x: origin.x + pixel.x * fit, y: origin.y + pixel.y * fit)
                }
                return handle.view?.viewPoint(forPixel: CGPoint(x: pixel.x, y: pixel.y), videoSize: imageSize)
            }
            for line in lines {
                guard let from = point(line.from), let to = point(line.to) else {
                    continue
                }
                let length = max(hypot(to.x - from.x, to.y - from.y), 0.001)
                let unit = CGPoint(x: (to.x - from.x) / length, y: (to.y - from.y) / length)
                var path = Path()
                path.move(to: CGPoint(x: from.x - unit.x * 14, y: from.y - unit.y * 14))
                path.addLine(to: CGPoint(x: to.x + unit.x * 14, y: to.y + unit.y * 14))
                context.stroke(path, with: .color(.green), lineWidth: 1.5)
            }
            if let hip, let centre = point(hip) {
                let dot = CGRect(x: centre.x - 6, y: centre.y - 6, width: 12, height: 12)
                context.fill(Path(ellipseIn: dot), with: .color(.yellow))
                context.stroke(Path(ellipseIn: dot), with: .color(.black), lineWidth: 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
            Text("Video and pose processing happens on this iPhone.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
