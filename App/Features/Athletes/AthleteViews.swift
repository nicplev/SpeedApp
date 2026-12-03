import SprintCore
import SwiftData
import SwiftUI

struct AthleteListView: View {
    @Query(sort: \Athlete.name) private var athletes: [Athlete]
    @Environment(\.modelContext) private var modelContext
    @State private var isAddingAthlete = false

    var body: some View {
        List {
            ForEach(athletes) { athlete in
                NavigationLink {
                    AthleteDetailView(athlete: athlete)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(athlete.name)
                            .font(.headline)
                        Text(runCount(athlete.runs.count))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete(perform: delete)
        }
        .overlay {
            if athletes.isEmpty {
                ContentUnavailableView(
                    "No athletes yet",
                    systemImage: "person.2",
                    description: Text("Add an athlete to keep their runs together.")
                )
            }
        }
        .navigationTitle("Athletes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Athlete", systemImage: "plus") {
                    isAddingAthlete = true
                }
            }
        }
        .sheet(isPresented: $isAddingAthlete) {
            NavigationStack {
                AthleteEditorView(athlete: nil)
            }
        }
    }

    private func runCount(_ count: Int) -> String {
        count == 1 ? "1 run" : "\(count) runs"
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(athletes[index])
        }
    }
}

/// Adds a new athlete or edits an existing one.
struct AthleteEditorView: View {
    let athlete: Athlete?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var heightCm: Double?
    @State private var legLengthCm: Double?
    @State private var bodyMassKg: Double?
    @State private var notes = ""

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .textContentType(.name)
            }
            Section {
                LabeledContent("Height (cm)") {
                    TextField("Optional", value: $heightCm, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Leg length (cm)") {
                    TextField("Optional", value: $legLengthCm, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Body mass (kg)") {
                    TextField("Optional", value: $bodyMassKg, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("Measurements")
            } footer: {
                Text("Height can be left empty. When the athlete stands tall and still at the start before a run, it is read from the video and offered on the result. Leg length lets the report show step length relative to the athlete's own legs. Measure it once, standing, from the hip bone to the floor.")
            }
            Section("Notes") {
                TextField("Notes", text: $notes, axis: .vertical)
                    .lineLimit(3...6)
            }
        }
        .navigationTitle(athlete == nil ? "New Athlete" : "Edit Athlete")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    dismiss()
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    save()
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard let athlete else {
            return
        }
        name = athlete.name
        heightCm = athlete.heightM.map { $0 * 100 }
        legLengthCm = athlete.legLengthM.map { $0 * 100 }
        bodyMassKg = athlete.bodyMassKg
        notes = athlete.notes
    }

    private func save() {
        let target: Athlete
        if let athlete {
            target = athlete
        } else {
            target = Athlete(name: name)
            modelContext.insert(target)
        }
        target.name = name.trimmingCharacters(in: .whitespaces)
        target.heightM = heightCm.map { $0 / 100 }
        target.legLengthM = legLengthCm.map { $0 / 100 }
        target.bodyMassKg = bodyMassKg
        target.notes = notes
        dismiss()
    }
}

struct AthleteDetailView: View {
    @Bindable var athlete: Athlete
    @State private var isEditing = false

    private var runs: [Run] {
        athlete.runs.sorted { $0.date > $1.date }
    }

    private var baseline: Run? {
        athlete.runs.first { $0.uuid == athlete.baselineRunID && $0.comparisonEligible }
    }

    var body: some View {
        List {
            Section {
                NavigationLink("Athlete profile") { CoachProfileView(athlete: athlete) }
            }
            Section("Measurements") {
                LabeledContent("Height", value: Format.centimetres(athlete.heightM))
                LabeledContent("Leg length", value: Format.centimetres(athlete.legLengthM))
                LabeledContent("Body mass", value: athlete.bodyMassKg.map { String(format: "%.1f kg", $0) } ?? "–")
            }

            Section {
                if runs.isEmpty {
                    Text("No runs yet. Start one from New Test.")
                        .foregroundStyle(.secondary)
                }
                ForEach(runs) { run in
                    NavigationLink {
                        RunDetailView(run: run)
                    } label: {
                        RunRow(run: run, baseline: baseline)
                    }
                        .swipeActions(edge: .leading) {
                            // A run known to be slower than a sprint is a
                            // different way of running: not a baseline.
                            if run.comparisonEligible && (run.intensityReading?.canBeBaseline ?? false) {
                                Button("Set as Baseline", systemImage: "flag") {
                                    athlete.baselineRunID = run.uuid
                                }
                                .tint(.blue)
                            }
                        }
                }
            } header: {
                Text("Runs")
            } footer: {
                if !runs.isEmpty {
                    Text("Swipe a run to set it as the baseline. Later sprints show their change from it. A run under \(Intensity.sprintFloor)% of the athlete's recent best is labelled a stride or tempo run: it cannot be the baseline and is not compared with it. Until the app's own accuracy has been measured, a change is shown without saying whether it is bigger than measurement noise.")
                }
            }
        }
        .navigationTitle(athlete.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") {
                    isEditing = true
                }
            }
        }
        .sheet(isPresented: $isEditing) {
            NavigationStack {
                AthleteEditorView(athlete: athlete)
            }
        }
    }
}

private struct RunRow: View {
    let run: Run
    let baseline: Run?

    private var reading: IntensityReading? {
        run.intensityReading
    }

    private var change: BaselineChange? {
        guard let baseline, baseline.uuid != run.uuid, run.comparisonEligible, baseline.comparisonEligible,
              run.poseModelID == baseline.poseModelID, run.analysisVersion == baseline.analysisVersion,
              run.session?.profileRaw == baseline.session?.profileRaw,
              let from = baseline.split20, let to = run.split20,
              // Only a sprint is compared with the baseline, and only when
              // the two were run like for like.
              reading?.canBeBaseline ?? true,
              run.conditions.isComparable(with: baseline.conditions) else {
            return nil
        }
        // The smallest real change comes from the Phase 6 validation. Until
        // then it is nil and the change is not called real.
        return BaselineChange(
            baseline: from,
            value: to,
            smallestRealChange: MeasuredAccuracy.current.smallestRealChange(of: "20 m time")
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(run.date, format: .dateTime.day().month().year().hour().minute())
                    .font(.subheadline)
                if baseline?.uuid == run.uuid {
                    Text("Baseline")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(.blue.opacity(0.12), in: Capsule())
                }
            }
            HStack(spacing: 16) {
                Text("20 m \(Format.seconds(run.split20))")
                    .font(.headline)
                    .monospacedDigit()
                if let change {
                    Text("\(Format.percent(change.percent)) from baseline")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if let reading, reading.band != nil {
                Text(reading.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if !run.conditions.isEmpty || run.cue != nil {
                Text([run.conditions.summary, run.cue.map { "Cue: \($0)" } ?? ""]
                    .filter { !$0.isEmpty }
                    .joined(separator: ". "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !run.flags.isEmpty {
                Label("\(run.flags.count) flagged", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }
}
