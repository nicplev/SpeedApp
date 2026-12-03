import AnalysisKit
import Charts
import SprintCore
import SwiftData
import SwiftUI

/// The Phase 1 result: timing only. Step metrics, joint angles and the PSR
/// panel join this screen in later phases.
struct ResultView: View {
    @Bindable var model: CaptureModel
    @Environment(\.modelContext) private var modelContext
    /// When this screen first showed the result. Runs saved after this
    /// moment, this one included, do not count towards its rating.
    @State private var ratedAt = Date()

    @State private var pendingRun: Run?
    @State private var saveError: String?

    var body: some View {
        List {
            if let output = model.output {
                if model.isDemo {
                    Section {
                        Label("Demo run on a drawn scene. These are not measurements.", systemImage: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                if let notice = model.notice {
                    Section {
                        Label(notice, systemImage: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                }

                if let athlete = model.athlete, let time = output.timing.splits.at20,
                   let advice = athlete.sessionAdvice(time: time, flags: output.timing.flags, date: ratedAt,
                    conditions: model.conditions, analysis: output.analysisVersion, pose: output.track.estimatorID,
                    profile: model.profile.rawValue, excluding: model.trial?.id) {
                    Section("This session") { SessionAdviceRow(advice: advice) }
                }
                Section("Movement") {
                    NavigationLink("Review limb angles") {
                        MovementDestination(folderName: model.folderName, timing: output.timing, demo: model.isDemo, liveTrack: output.track)
                    }
                }

                TimingReportSections(
                    timing: output.timing,
                    quality: output.quality,
                    poseModelID: output.track.estimatorID,
                    intensity: intensity(of: output.timing)
                )

                if let height = output.standingHeight {
                    StandingHeightSection(
                        estimate: height,
                        athlete: model.athlete
                    )
                } else if let athlete = model.athlete, athlete.heightM == nil, !model.isDemo {
                    StandingHeightHint(name: athlete.name)
                }

                Section {
                    LabeledContent("Conditions", value: model.conditions.isEmpty ? "Not recorded" : model.conditions.summary)
                    RunFeedbackFields(cue: $model.cue, feel: $model.feel, note: $model.runNote)
                        .disabled(model.isSaved)
                } header: {
                    Text("About this run")
                } footer: {
                    Text(model.isSaved
                        ? "Saved with the run. To change it, open the run from the Runs tab."
                        : "Optional, and saved with the run. Ask how it felt before showing the time.")
                }

                Section {
                    Button(model.isSaved ? "Saved" : saveTitle) {
                        save()
                    }
                    .disabled(model.isSaved)
                    Button("Save and repeat with same athlete") {
                        if save() { model.runAgain() }
                    }
                    Button("Close to field log") {
                        model.finish()
                    }
                } footer: {
                    if !model.isSaved {
                        Text("The recording and result are kept in Runs → Field trials. Saving also adds the result to the athlete’s history.")
                    }
                }
            } else {
                ContentUnavailableView("No result", systemImage: "stopwatch")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if model.output != nil {
                Button("Save and select next athlete") {
                    if save() { model.finish(); model.athlete = nil; model.feel = nil; model.runNote = "" }
                }.buttonStyle(.borderedProminent).frame(maxWidth: .infinity).padding(8).background(.bar)
            }
        }
        .alert("Could not save run", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("OK") { saveError = nil }
        } message: { Text(saveError ?? "") }
    }

    /// Rated against the athlete's saved runs. Once this run is saved it is
    /// one of them, and is left out by its time stamp being the latest.
    private func intensity(of timing: TimingResult) -> IntensityReading? {
        guard let athlete = model.athlete, let output = model.output, !model.isDemo, let time = timing.splits.at20 else {
            return nil
        }
        return athlete.intensityReading(time: time, flags: timing.flags, date: ratedAt, conditions: model.conditions, analysis: output.analysisVersion, pose: output.track.estimatorID, profile: model.profile.rawValue, excluding: model.trial?.id)
    }

    private var saveTitle: String {
        if let athlete = model.athlete {
            return "Save to \(athlete.name)"
        }
        return "Save as Guest"
    }

    @discardableResult private func save() -> Bool {
        if model.isSaved { return true }
        guard let run = pendingRun ?? model.makeRun() else { return false }
        if pendingRun == nil {
            modelContext.insert(run)
            pendingRun = run
        }
        run.note = RunContextText.stored(model.runNote)
        run.feel = model.feel
        run.cue = RunContextText.stored(model.cue)
        do {
            try modelContext.save()
            try model.markSaved()
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }
}

/// The timing report itself, shared by the result screen and by a saved run.
struct TimingReportSections: View {
    let timing: TimingResult
    let quality: RunQuality
    let poseModelID: String
    /// Nil for a guest run.
    var intensity: IntensityReading?

    var body: some View {
        if !timing.flags.isEmpty {
            Section("Check before trusting this run") {
                ForEach(timing.flags.sorted { $0.rawValue < $1.rawValue }, id: \.self) { flag in
                    Label(flag.message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }

        Section("From hip movement threshold") {
            BigRow(title: "20 m", value: Format.seconds(timing.splits.at20))
            if let intensity {
                IntensityRow(reading: intensity)
            }
            LabeledContent("Start to 5 m", value: Format.seconds(timing.splits.at5))
            LabeledContent("Start to 10 m", value: Format.seconds(timing.splits.at10))
            LabeledContent("10 to 20 m", value: Format.seconds(timing.splits.segment10to20))
            LabeledContent(timing.crossings == nil ? "Legacy top speed" : "Peak within 20 m", value: Format.speed(timing.topSpeed?.speed))
        }

        if let segment = timing.splits.segment10to20 {
            Section {
                SegmentContext(segment: segment)
            }
        }

        Section {
            SpeedChart(timing: timing)
        } header: {
            Text("Speed, metres per second")
        } footer: {
            Text("Hip speed averaged over a tenth of a second, from the start frame. The marks show where the hip crossed 5, 10 and 20 m.")
        }

        Section {
            LabeledContent("Frame rate", value: String(format: "%.0f fps", timing.frameRate))
            LabeledContent("Calibration", value: calibrationText(quality.calibration))
            LabeledContent("Image scale", value: String(format: "%.0f px per metre", quality.pixelsPerMetre))
            LabeledContent("Pose model", value: poseModelID)
            LabeledContent(timing.crossings == nil ? "Frames bridged" : "Frames without trusted hip", value: "\(timing.bridgedFrames)")
        } header: {
            Text("How this was recorded")
        } footer: {
            Text("Time starts at the first frame the hip has moved \(Format.centimetres(timing.start.onsetThreshold)) from the set position. \(onsetNote(timing.start))")
        }



    }

    private func calibrationText(_ kind: CalibrationKind) -> String {
        switch kind {
        case .none: return "None"
        case .singleLine: return "One row of markers"
        case .ground: return "Both lane lines"
        }
    }

    private func onsetNote(_ start: StartResult) -> String {
        guard let onset = start.extrapolatedOnsetTime else {
            return ""
        }
        let lead = start.time - onset
        return String(format: "The first movement is estimated %.2f s before that.", lead)
    }


}

/// The 10 to 20 m split beside published race analyses, fastest first, with
/// this run in its place. Closed until asked for: it is context, not a result.
///
/// Only this segment is shown. The reference races are timed from the gun
/// and this app from the first hip movement, so any split that starts at
/// 0 m would not compare. Between two lines the start convention cancels.
struct SegmentContext: View {
    let segment: Double

    private struct Row: Identifiable {
        let id: String
        let title: String
        let detail: String?
        let time: Double
        let isThisRun: Bool
    }

    private var rows: [Row] {
        var rows = ReferenceData.segment10to20Ladder.compactMap { race -> Row? in
            guard let time = race.segment10to20 else {
                return nil
            }
            return Row(
                id: race.id,
                title: race.athlete,
                detail: String(format: "%@, %.2f s for 100 m", race.round, race.time),
                time: time,
                isThisRun: false
            )
        }
        rows.append(Row(id: "this run", title: "This run", detail: nil, time: segment, isThisRun: true))
        // Stable for equal times: a reference race stays ahead of the run.
        return rows.enumerated()
            .sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
            .map { $0.element }
    }

    var body: some View {
        DisclosureGroup("10 to 20 m in context") {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                            .fontWeight(row.isThisRun ? .semibold : .regular)
                        if let detail = row.detail {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text(Format.seconds(row.time))
                        .fontWeight(row.isThisRun ? .semibold : .regular)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            Text("\(ReferenceData.event): out of blocks, in spikes, on a track. This is context, not a target. \(ReferenceData.johnsonNote) \(ReferenceData.citation)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Hip speed against time from the start, with the split crossings marked.
struct SpeedChart: View {
    let timing: TimingResult

    private struct Point: Identifiable {
        let time: Double
        let speed: Double
        var id: Double { time }
    }

    private struct Crossing: Identifiable {
        let label: String
        let time: Double
        var id: String { label }
    }

    /// From the start frame to a little past the finish, or to the end of
    /// the track if the finish was never reached.
    private var points: [Point] {
        let start = timing.start.time
        if let course = timing.courseSpeeds {
            return course.map { Point(time: $0.time - start, speed: $0.speed) }
        }
        let end = timing.splits.at20.map { start + $0 + 0.3 } ?? Double.infinity
        let running = timing.samples.filter { $0.time >= start && $0.time <= end }
        return Kinematics.windowedSpeeds(in: running, window: 0.1)
            .map { Point(time: $0.time - start, speed: max(0, $0.speed)) }
    }

    private var crossings: [Crossing] {
        [("5 m", timing.splits.at5), ("10 m", timing.splits.at10), ("20 m", timing.splits.at20)]
            .compactMap { label, time in time.map { Crossing(label: label, time: $0) } }
    }

    var body: some View {
        let points = self.points
        if points.count < 3 {
            Text("Not enough of the run was tracked to draw the speed curve.")
                .foregroundStyle(.secondary)
        } else {
            Chart {
                ForEach(points) { point in
                    LineMark(
                        x: .value("Seconds from the start", point.time),
                        y: .value("Metres per second", point.speed)
                    )
                    .interpolationMethod(.linear)
                }
                ForEach(crossings) { crossing in
                    RuleMark(x: .value("Seconds from the start", crossing.time))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .top, alignment: .center) {
                            Text(crossing.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                }
            }
            // The unit for the vertical axis is in the section header; an
            // axis label there collides with the 20 m mark.
            .chartXAxisLabel("Seconds from the start")
            .chartYScale(domain: 0...max(10, (points.map { $0.speed }.max() ?? 10) + 1))
            .frame(height: 200)
            .padding(.top, 8)
            .accessibilityLabel("Speed curve")
            .accessibilityValue(summary(points))
        }
    }

    private func summary(_ points: [Point]) -> String {
        guard let top = points.max(by: { $0.speed < $1.speed }) else {
            return ""
        }
        return String(format: "Speed rises to %.1f metres per second, %.1f seconds after the start.", top.speed, top.time)
    }
}

private struct BigRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3)
            Spacer()
            Text(value)
                .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                .monospacedDigit()
        }
    }
}
