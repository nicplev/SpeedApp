import PoseKit
import SprintCore
import SwiftUI

struct SettingsView: View {
    /// Which pose model analyses the next run. Read by `PoseModelChoice.current`.
    @AppStorage(PoseModelChoice.defaultsKey) private var poseModel = PoseModelChoice.appleVision

    var body: some View {
        List {
            Section {
                Picker("Pose model", selection: $poseModel) {
                    ForEach(PoseModelChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                if let modelID = poseModel.modelID {
                    LabeledContent("Stored with each run as", value: modelID)
                }
            } header: {
                Text("Analysis")
            } footer: {
                Text(poseModelNote)
            }
            Section("Coaching") {
                NavigationLink("Pilot connection") { CoachConnectionSettings() }
            }
            Section("How the numbers are made") {
                NavigationLink("PSR Formula") {
                    FormulaView()
                }
                NavigationLink("Contact Definition") {
                    ContactDefinitionView()
                }
                NavigationLink("Accuracy") {
                    AccuracyView()
                }
            }
            Section {
                NavigationLink("Field Recording") {
                    FieldKitView()
                }
                NavigationLink("Camera Formats") {
                    CameraSheetView()
                }
            } header: {
                Text("Field testing")
            } footer: {
                Text("Record plain clips for testing, and read what this iPhone's cameras can record.")
            }
            Section {
                LabeledContent("Formula version", value: PSRFormula.version)
                LabeledContent("Contact definition", value: ContactDefinition.current.version)
            } footer: {
                Text("Video and raw pose stay on this iPhone. From an athlete’s profile you can save their name, timing and gate summaries to Firebase. Generating an AI draft sends selected measurements to OpenAI and saves the draft in the Firebase pilot when connected.")
            }
        }
        .navigationTitle("Settings")
    }

    private var poseModelNote: String {
        if poseModel.isInstalled {
            return "The pose model finds the athlete's joints in each frame. Every run records which model measured it, so the same test run under each can be compared in Runs. Saved runs are not re-measured when this changes."
        }
        return "No YOLO model is built into this copy of the app, so a run cannot be analysed with it. Add an exported yolo…-pose.mlpackage to App/Resources and build again, or choose Apple Vision."
    }
}

/// The formula, shown in the app as the brief requires. The rows are read
/// back from the scoring code, so this screen cannot drift from the scores.
struct FormulaView: View {
    @State private var split: SprintSplit = .first10

    var body: some View {
        List {
            Section {
                Picker("Split", selection: $split) {
                    ForEach(SprintSplit.allCases, id: \.self) { split in
                        Text(split.rawValue).tag(split)
                    }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Each sub-score is a straight line between two anchors: 0 at one, 100 at the other, and clamped outside. Each score is the weighted mean of its sub-scores, rounded to a whole number.")
            }

            ForEach(Quality.allCases, id: \.self) { quality in
                Section(quality.rawValue) {
                    ForEach(PSRFormula.rows(for: split).filter { $0.quality == quality }) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(row.name)
                                Spacer()
                                Text(weightText(row.weight))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Text("0 at \(Format.decimal(row.anchor.zeroAt)) \(row.unit), 100 at \(Format.decimal(row.anchor.hundredAt)) \(row.unit)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                Text("Version \(PSRFormula.version). The anchors and weights are draft starting values, not published norms. They will be recalibrated on real runs, and the version changes when they do.")
                    .font(.subheadline)
            }
        }
        .navigationTitle("PSR Formula")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func weightText(_ weight: Decimal) -> String {
        let percent = NSDecimalNumber(decimal: weight * 100).doubleValue
        return String(format: "%.0f%%", percent)
    }
}

struct ContactDefinitionView: View {
    var body: some View {
        List {
            Section {
                Text(ContactDefinition.current.touchdown)
                Text(ContactDefinition.current.toeOff)
            } footer: {
                Text("Version \(ContactDefinition.current.version). The rule decides the number: against a force plate, video tends to read contact a little long and flight a little short. The same rule is used for every run so runs stay comparable.")
            }
        }
        .navigationTitle("Contact Definition")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The app's own measured accuracy. Empty until the field validation is done.
struct AccuracyView: View {
    private let accuracy = MeasuredAccuracy.notYetMeasured

    var body: some View {
        List {
            Section {
                ForEach(accuracy.entries) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.metric)
                        if entry.isMeasured, let error = entry.typicalError, let count = entry.sampleSize {
                            Text(String(format: "Typical error %.3f %@ against %@, %d samples", error, entry.unit, entry.reference.lowercased(), count))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Not yet measured. Planned check: \(entry.reference.lowercased()).")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("These figures will come from this app's own field tests, with sample sizes and limits stated. Until then no accuracy is claimed.")
            }
        }
        .navigationTitle("Accuracy")
        .navigationBarTitleDisplayMode(.inline)
    }
}
