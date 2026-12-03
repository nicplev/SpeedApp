import AnalysisKit
import SprintCore
import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct FieldTrialsView: View {
    @State private var entries: [TrialCSV.Entry] = []
    @State private var export = CSVFile("")
    @State private var filename = ""
    @State private var exporting = false
    @State private var error: String?
    @State private var session: UUID?

    private var selected: [TrialCSV.Entry] {
        entries.filter { session == nil || $0.trial.sessionID == session }
    }

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            if entries.isEmpty && error == nil {
                Text("Attempts from the field-pilot build appear here, including interrupted and rejected recordings.")
            } else if !entries.isEmpty {
                Section {
                    Picker("Session", selection: $session) {
                        Text("All sessions").tag(UUID?.none)
                        ForEach(Array(Set(entries.map { $0.trial.sessionID })).sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
                            Text(String(id.uuidString.prefix(8))).tag(Optional(id))
                        }
                    }
                    Button("Export attempts and paired splits") { prepare(TrialCSV.sessions(selected), "sprint-attempts") }
                    Button("Export crossing frames") { prepare(TrialCSV.events(selected), "sprint-crossings") }
                }
                ForEach(selected, id: \.trial.id) { entry in
                    NavigationLink {
                        FieldTrialDetail(trial: entry.trial, gates: entry.gates)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(entry.trial.athlete + (entry.trial.demo ? " · Demo" : ""))
                            Text("\(entry.trial.date.formatted()) · \(entry.trial.state.rawValue.capitalized) · \(entry.trial.id.uuidString.prefix(8))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Field trials")
        .onAppear {
            do {
                let listing = try FieldTrialStore.list()
                entries = listing.entries
                error = listing.unreadable.isEmpty ? nil : "Excluded unreadable attempts: " + listing.unreadable.joined(separator: ", ")
            }
            catch { self.error = error.localizedDescription }
        }
        .fileExporter(isPresented: $exporting, document: export, contentType: .commaSeparatedText, defaultFilename: filename) { result in
            if case .failure(let failure) = result { error = failure.localizedDescription }
        }
    }

    private func prepare(_ csv: String, _ name: String) {
        export = CSVFile(csv)
        filename = name
        exporting = true
    }
}

struct FieldTrialDetail: View {
    let trial: FieldTrial
    @Query(sort: \Athlete.name) private var athletes: [Athlete]
    @Environment(\.modelContext) private var context
    @State private var target: Athlete?
    @State private var recovered = false
    @State private var five: String
    @State private var ten: String
    @State private var twenty: String
    @State private var equipment: String
    @State private var note: String
    @State private var message: String?
    @State private var archive: URL?
    @State private var busy = false

    init(trial: FieldTrial, gates: GateReadings) {
        self.trial = trial
        _five = State(initialValue: gates.at5.map { String($0) } ?? "")
        _ten = State(initialValue: gates.at10.map { String($0) } ?? "")
        _twenty = State(initialValue: gates.at20.map { String($0) } ?? "")
        _equipment = State(initialValue: gates.equipment)
        _note = State(initialValue: gates.note)
    }

    private var readings: GateReadings? {
        let inputs = [five, ten, twenty].map { $0.trimmingCharacters(in: .whitespaces) }
        let numbers = inputs.map { Double($0.replacingOccurrences(of: ",", with: ".")) }
        guard zip(inputs, numbers).allSatisfy({ $0.isEmpty || $1 != nil }) else { return nil }
        let readings = GateReadings(at5: numbers[0], at10: numbers[1], at20: numbers[2], equipment: equipment, note: note)
        return readings.valid ? readings : nil
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Attempt", value: trial.id.uuidString).textSelection(.enabled)
                LabeledContent("Status", value: recovered ? "Saved" : trial.state.rawValue.capitalized)
                if trial.demo { Text("Synthetic demo").foregroundStyle(.secondary) }
                if let reason = trial.reason { Text(reason) }
                if !trial.flags.isEmpty { Text(trial.flags.joined(separator: ", ")) }
            }
            Section {
                LabeledContent("0 m start beam", value: "0.000 s")
                TextField("5 m elapsed seconds", text: $five).keyboardType(.decimalPad)
                TextField("10 m elapsed seconds", text: $ten).keyboardType(.decimalPad)
                TextField("20 m elapsed seconds", text: $twenty).keyboardType(.decimalPad)
                TextField("Gate make, model, beam height and mode", text: $equipment)
                TextField("Trial notes or missed beam", text: $note, axis: .vertical)
                if readings == nil { Text("Enter positive, increasing elapsed times. Leave missed gates blank.").foregroundStyle(.red) }
                Button("Save gate readings") {
                    guard let readings else { return }
                    do {
                        try FieldTrialStore.write(readings, name: "gates.json", in: RunFiles.folder(named: trial.id.uuidString))
                        archive = nil
                        message = "Gate readings saved."
                    } catch { message = error.localizedDescription }
                }.disabled(readings == nil)
            } header: { Text("Four-station gate clock") } footer: {
                Text("Copy cumulative readings from the start beam. Movement-start times use a different start event.")
            }
            if trial.state == .review && !recovered {
                Section("Retained result") {
                    Picker("Save to", selection: $target) {
                        Text("Guest").tag(Athlete?.none)
                        ForEach(athletes) { Text($0.name).tag(Athlete?.some($0)) }
                    }
                    Button("Add retained result to history") {
                        do {
                            try FieldTrialStore.saveRetained(trial, athlete: target, context: context)
                            recovered = true
                            archive = nil
                        } catch { message = error.localizedDescription }
                    }
                }
            }
            Section {
                ForEach([5, 10, 20], id: \.self) { end in
                    let start = end == 20 ? 10 : (end == 10 ? 5 : 0)
                    let app = trial.interval(from: Double(start), to: Double(end))
                    let reference = readings.flatMap { g in
                        g.time(at: start).flatMap { initial in g.time(at: end).map { $0 - initial } }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(start)–\(end) m").font(.headline)
                        Text("App \(Format.seconds(app)) · Gates \(Format.seconds(reference))")
                        if let app, let reference {
                            Text(String(format: "App minus gates %+.0f ms", (app - reference) * 1000))
                                .font(.caption)
                        }
                    }
                }
            } header: { Text("Station-to-station comparison") }
            footer: { Text("A blank indicates a missing gate reading or video crossing. Differences use the entries shown above.") }
            Section("Video evidence") {
                ForEach(trial.crossings, id: \.distance) { event in
                    if !trial.demo, let before = event.beforeTime, let after = event.afterTime {
                        NavigationLink("\(Int(event.distance)) m · \(event.status.rawValue)") {
                            CrossingFrames(id: trial.id, event: event, before: before, after: after)
                        }
                    } else {
                        LabeledContent("\(Int(event.distance)) m", value: event.status.rawValue)
                    }
                }
            }
            Section {
                Button(busy ? "Preparing ZIP…" : "Prepare original-data ZIP") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            let folder = try RunFiles.folder(named: trial.id.uuidString)
                            archive = try await Task.detached { try FieldTrialStore.bundle(folder: folder) }.value
                        } catch { message = error.localizedDescription }
                    }
                }.disabled(busy)
                if let archive { ShareLink("Share ZIP", item: archive) }
                if let message { Text(message).font(.footnote) }
            }
        }
        .navigationTitle(trial.athlete)
        .onAppear { target = athletes.first { $0.createdAt == trial.athleteCreatedAt } }
    }
}

private struct CrossingFrames: View {
    let id: UUID
    let event: CrossingEvidence
    let before: Double
    let after: Double
    @State private var images: [CGImage] = []
    @State private var error: String?

    var body: some View {
        List {
            if let error { Text(error) }
            ForEach(Array(images.enumerated()), id: \.offset) { index, image in
                VStack(alignment: .leading) {
                    Text(index == 0 ? "Before crossing" : "After crossing")
                    Text(String(format: "Frame %d · %.5f s", (index == 0 ? event.beforeFrame : event.afterFrame) ?? 0, index == 0 ? before : after))
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                }
            }
        }.navigationTitle("\(Int(event.distance)) m evidence")
        .task {
            do {
                let reader = ClipReader(url: RunFiles.video(in: try RunFiles.folder(named: id.uuidString)))
                images = [try await reader.image(at: before), try await reader.image(at: after)]
            } catch { self.error = "Could not load these video frames. " + error.localizedDescription }
        }
    }
}
