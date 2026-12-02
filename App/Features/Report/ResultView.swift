import AnalysisKit
import SprintCore
import SwiftData
import SwiftUI

/// The Phase 1 result: timing only. Step metrics, joint angles and the PSR
/// panel join this screen in later phases.
struct ResultView: View {
    @Bindable var model: CaptureModel
    @Environment(\.modelContext) private var modelContext
    @State private var saved = false

    var body: some View {
        List {
            if let output = model.output {
                let timing = output.timing

                if model.isDemo {
                    Section {
                        Label("Demo run on a drawn scene. These are not measurements.", systemImage: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Time") {
                    BigRow(title: "20 m", value: Format.seconds(timing.splits.at20))
                    LabeledContent("0 to 5 m", value: Format.seconds(timing.splits.at5))
                    LabeledContent("0 to 10 m", value: Format.seconds(timing.splits.at10))
                    LabeledContent("10 to 20 m", value: Format.seconds(timing.splits.segment10to20))
                    LabeledContent("Top speed", value: Format.speed(timing.topSpeed?.speed))
                }

                Section {
                    LabeledContent("Frame rate", value: String(format: "%.0f fps", timing.frameRate))
                    LabeledContent("Calibration", value: calibrationText(output.quality.calibration))
                    LabeledContent("Image scale", value: String(format: "%.0f px per metre", output.quality.pixelsPerMetre))
                    LabeledContent("Pose model", value: output.track.estimatorID)
                    LabeledContent("Frames bridged", value: "\(timing.bridgedFrames)")
                } header: {
                    Text("How this was recorded")
                } footer: {
                    Text("Time starts at the first frame the hip has moved \(Format.centimetres(timing.start.onsetThreshold)) from the set position. \(onsetNote(timing.start))")
                }

                if !timing.flags.isEmpty {
                    Section("Check before trusting this run") {
                        ForEach(timing.flags.sorted { $0.rawValue < $1.rawValue }, id: \.self) { flag in
                            Label(flag.message, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    }
                }

                Section {
                    ForEach(MetricGroup.allCases, id: \.self) { group in
                        LabeledContent(groupTitle(group), value: availabilityText(group.availability(for: output.quality)))
                    }
                } header: {
                    Text("What this recording supports")
                } footer: {
                    Text("Contact and flight, joint angles, and ankle and foot are not built yet. This shows what they will be able to report from a recording like this one.")
                }

                Section {
                    Button(saved ? "Saved" : saveTitle) {
                        save()
                    }
                    .disabled(saved)
                    Button("Run Again") {
                        model.runAgain()
                    }
                    Button("Done") {
                        model.finish()
                    }
                }
            } else {
                ContentUnavailableView("No result", systemImage: "stopwatch")
            }
        }
    }

    private var saveTitle: String {
        if let athlete = model.athlete {
            return "Save to \(athlete.name)"
        }
        return "Save as Guest"
    }

    private func save() {
        guard let run = model.makeRun() else {
            return
        }
        modelContext.insert(run)
        saved = true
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

    private func groupTitle(_ group: MetricGroup) -> String {
        switch group {
        case .splitTimes: return "Split times"
        case .distances: return "Distances"
        case .contactAndFlight: return "Contact and flight"
        case .jointAngles: return "Joint angles"
        case .ankleAndFoot: return "Ankle and foot"
        }
    }

    private func availabilityText(_ availability: Availability) -> String {
        switch availability {
        case .available: return "Yes"
        case .lowConfidence(let reason): return "Low confidence. \(reason)"
        case .unavailable(let reason): return "No. \(reason)"
        }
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
