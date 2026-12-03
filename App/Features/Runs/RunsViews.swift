import SprintCore
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Every saved run, newest first, whoever ran it. Guest runs live here and
/// nowhere else.
struct RunListView: View {
    @Query(sort: \Run.date, order: .reverse) private var runs: [Run]
    @Environment(\.modelContext) private var modelContext

    @State private var exporting = false
    @State private var csv = CSVFile("")
    @State private var exportError: String?

    var body: some View {
        List {
            ForEach(runs) { run in
                NavigationLink {
                    RunDetailView(run: run)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(run.athlete?.name ?? "Guest")
                                .font(.headline)
                            Spacer()
                            Text(Format.seconds(run.split20))
                                .font(.headline)
                                .monospacedDigit()
                        }
                        HStack {
                            Text(run.date, format: .dateTime.day().month().hour().minute())
                            if let band = run.intensityReading?.band {
                                Text(band.title)
                            }
                            if !run.flags.isEmpty {
                                Label("\(run.flags.count) flagged", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.orange)
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete(perform: delete)
        }
        .overlay {
            if runs.isEmpty {
                ContentUnavailableView(
                    "No runs yet",
                    systemImage: "stopwatch",
                    description: Text("Saved runs appear here. Start one from New Test.")
                )
            }
        }
        .navigationTitle("Runs")
        .toolbar {
            NavigationLink("Field trials") { FieldTrialsView() }
            Button("Export saved history", systemImage: "square.and.arrow.up") {
                csv = CSVFile(FieldTrialStore.historyCSV(runs))
                exporting = true
            }.disabled(runs.isEmpty)
        }
        .fileExporter(isPresented: $exporting, document: csv, contentType: .commaSeparatedText, defaultFilename: "sprint-saved-history") { outcome in
            if case .failure(let error) = outcome { exportError = error.localizedDescription }
        }
        .alert("Export failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK") { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            let run = runs[index]
            // The video and pose track go with the record.
            RunFiles.remove(named: run.folderName)
            modelContext.delete(run)
        }
    }
}

/// One saved run. The full report is shown from the result kept beside the
/// video; if that file is gone, the stored split times still are.
struct RunDetailView: View {
    let run: Run
    @State private var stored: StoredResult?
    @State private var videoBytes: Int64?

    var body: some View {
        List {
            Section {
                LabeledContent("Athlete", value: run.athlete?.name ?? "Guest")
                LabeledContent("Date") {
                    Text(run.date, format: .dateTime.day().month().year().hour().minute())
                }
                if run.poseModelID.hasPrefix("synthetic") {
                    Label("Demo run on a drawn scene. These are not measurements.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }

            Section("Movement") {
                NavigationLink("Review limb angles") { ArchivedMovement(run: run) }
            }
            if let stored {
                TimingReportSections(
                    timing: stored.timing,
                    quality: stored.quality,
                    poseModelID: run.poseModelID,
                    intensity: run.intensityReading
                )
                if let height = stored.standingHeight {
                    StandingHeightSection(
                        estimate: height,
                        athlete: run.athlete
                    )
                }
            } else {
                Section("Time") {
                    LabeledContent("20 m", value: Format.seconds(run.split20))
                    if let intensity = run.intensityReading {
                        IntensityRow(reading: intensity)
                    }
                    LabeledContent("0 to 5 m", value: Format.seconds(run.split5))
                    LabeledContent("0 to 10 m", value: Format.seconds(run.split10))
                    LabeledContent("Top speed", value: Format.speed(run.topSpeed))
                }
                if !run.flags.isEmpty {
                    Section("Check before trusting this run") {
                        ForEach(run.flags.sorted { $0.rawValue < $1.rawValue }, id: \.self) { flag in
                            Label(flag.message, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }

            RunContextEditor(run: run)

            Section {
                LabeledContent("Analysis", value: run.analysisVersion)
                LabeledContent("Formula", value: run.formulaVersion)
                LabeledContent("Picture", value: "\(run.width) × \(run.height)")
                if let session = run.session {
                    LabeledContent("Device", value: session.deviceModel)
                    if let residual = session.calibrationResidual {
                        LabeledContent("Largest marker error", value: Format.centimetres(residual))
                    }
                }
                if let videoBytes {
                    LabeledContent("Video", value: ByteCountFormatter.string(fromByteCount: videoBytes, countStyle: .file))
                } else {
                    LabeledContent("Video", value: "None kept")
                }
            } header: {
                Text("Versions and files")
            } footer: {
                Text("Runs are only compared like with like: the versions say which rules produced these numbers.")
            }
        }
        .navigationTitle(Format.seconds(run.split20))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            load()
        }
    }

    private func load() {
        guard let name = run.folderName, let folder = try? RunFiles.folder(named: name) else {
            return
        }
        if let data = try? Data(contentsOf: RunFiles.result(in: folder)) {
            stored = try? JSONDecoder().decode(StoredResult.self, from: data)
        }
        if let size = try? RunFiles.video(in: folder).resourceValues(forKeys: [.fileSizeKey]).fileSize {
            videoBytes = Int64(size)
        }
    }
}
