import SprintCore
import SwiftUI

struct CoachProfileView: View {
    let athlete: Athlete
    @State private var angles: [StationAngle] = []
    @State private var loadedRun: UUID?
    @State private var submitted: ProfileEvidence?
    @State private var draft: CoachDraft?
    @State private var message: String?
    @State private var busy = false
    @State private var confirm = false
    @State private var connection: CoachConnection?

    var body: some View {
        let profile = CoachProfile(runs: athlete.runs)
        let facts = ProfileEvidence(phases: profile.phases, anglesAt5m: loadedRun == profile.latest?.uuid ? angles : [])
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(athlete.name).font(.title.bold())
                    if let run = profile.latest {
                        Text("Latest sprint · \(run.date.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(.secondary)
                    }
                }
                if let reason = profile.explanation { Text(reason) }
                if let latest = profile.latest { NavigationLink("Open latest run") { RunDetailView(run: latest) } }
            }
            PilotUploadSection(athlete: athlete, connection: connection)
            if facts.phases.isEmpty, let run = profile.latest {
                if run.comparisonEligible, let time = run.split20 {
                    Section("Baseline recording") {
                        LabeledContent("Movement start to 20 m", value: Format.seconds(time))
                        LabeledContent("Movement start to 5 m", value: Format.seconds(run.split5))
                        Text("Repeat with the same setup and recorded conditions to build this athlete’s own comparison.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Movement evidence") {
                    NavigationLink("Inspect source frames") { ArchivedMovement(run: run) }
                }
            }
            if !facts.phases.isEmpty {
                Section {
                    ForEach(facts.phases, id: \.phase) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack { Text(row.phase.label).font(.headline); Spacer(); Text(Self.delta(row)).monospacedDigit() }
                            Text(String(format:"Latest %.3f s  ·  Prior median %.3f s", Double(row.latestMS)/1000, Double(row.medianMS)/1000))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    DisclosureGroup("\(profile.prior.count) comparison runs") {
                        ForEach(profile.prior) { run in
                            NavigationLink(run.date.formatted(date: .abbreviated, time: .shortened)) { RunDetailView(run: run) }
                        }
                    }
                } header: { Text("Split comparison") }
                footer: { Text("Matched start, surface, footwear, wind, capture profile and analysis within 12 weeks. Field measurement error is still unknown.") }

                let advice = submitted == facts ? draft : nil
                let faster = facts.phases.filter { $0.difference < 0 }.min { Double($0.difference)/Double($0.medianMS) < Double($1.difference)/Double($1.medianMS) }
                let slower = facts.phases.filter { $0.difference > 0 }.max { Double($0.difference)/Double($0.medianMS) < Double($1.difference)/Double($1.medianMS) }
                let strength = advice.flatMap { d in facts.phases.first { $0.phase == d.strength } } ?? faster
                let focus = advice.flatMap { d in facts.phases.first { $0.phase == d.priority } } ?? slower
                Section(advice == nil ? "Coach observations" : "AI-assisted coach draft") {
                    observation("Strength to check", row: strength, empty: "No split was faster than its prior median.")
                    observation("Development focus", row: focus, empty: "No split was slower than its prior median.")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Try next session").font(.headline)
                        Text(advice?.experiment.text ?? focus?.phase.experiment ?? SessionExperiment.repeatProtocol.text)
                    }
                }
                Section("Movement evidence at 5 m") {
                    if loadedRun != profile.latest?.uuid { ProgressView("Checking saved pose") }
                    else if angles.isEmpty { Text("No usable projected angles at a measured 5 m crossing.") }
                    else {
                        ForEach(angles, id: \.self) { a in
                            LabeledContent("\(a.side.rawValue.capitalized) \(a.joint.rawValue)", value: "\(a.degrees)°")
                        }
                        Text("First observed frame at or beyond the crossing. Use the side view to check landmark placement.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let joint = advice?.inspect { Text("AI review prompt: inspect the \(joint.rawValue) landmarks at 5 m.") }
                    if let latest = profile.latest { NavigationLink("Inspect source frames") { ArchivedMovement(run: latest) } }
                }
                Section {
                    if connection == nil {
                        NavigationLink("Connect the hosted AI pilot") { CoachConnectionSettings() }
                    } else {
                        Button(busy ? "Preparing draft…" : "Review data and generate AI draft") { confirm = true }
                            .disabled(busy || loadedRun != profile.latest?.uuid)
                    }
                    if let message { Text(message).font(.footnote) }
                } footer: { Text("The comparison works on this device. AI is optional. Each request shares the three split comparisons and available 5 m angle readings.") }
            }
        }
        .navigationTitle("Athlete profile").navigationBarTitleDisplayMode(.inline)
        .onAppear { connection = CoachConnection.read() }
        .task(id: profile.latest?.uuid) {
            submitted = nil; draft = nil; message = nil; loadedRun = nil; angles = []
            guard let run = profile.latest else { return }
            let id = run.uuid
            if !profile.phases.isEmpty, let name = run.folderName, let folder = try? RunFiles.folder(named: name) {
                let poseID = run.poseModelID
                let analysis = run.analysisVersion
                let context = await Task.detached {
                    guard let timing = try? FieldTrialStore.load(StoredResult.self, name: "result.json", in: folder) else { return [StationAngle]() }
                    guard let track = try? FieldTrialStore.load(PoseTrack.self, name: "pose.json", in: folder),
                          track.estimatorID == poseID, timing.analysisVersion == analysis else { return [StationAngle]() }
                    return CoachProfile.angleContext(track: track, timing: timing.timing)
                }.value
                guard !Task.isCancelled else { return }
                angles = context
            }
            loadedRun = id
        }
        .alert("Send measurements for an AI draft?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Send and generate") {
                guard let connection, !busy else { return }
                busy = true; message = nil
                Task { @MainActor in
                    defer { busy = false }
                    do {
                        let athleteID = connection.isFirebasePilot ? try PilotSummary.identity(for: athlete).id : nil
                        let result = try await CoachService.draft(for: facts, connection: connection,
                                                                 athleteID: athleteID, runID: profile.latest?.uuid)
                        draft = result; submitted = facts; message = "Draft ready for coach review."
                    } catch { message = error.localizedDescription }
                }
            }
        } message: {
            Text("Send the three latest and median split times, comparison counts and \(facts.anglesAt5m.count) projected angle readings to \(connection?.endpoint.host ?? "your pilot") and OpenAI? \(connection?.isFirebasePilot == true ? "Firebase saves the evidence and draft with athlete and run reference codes. OpenAI receives only the measurements." : "The request contains only measurements.")")
        }
    }

    private func observation(_ title: String, row: PhaseComparison?, empty: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            if let row { Text("\(row.phase.label) was \(Self.delta(row)) than the prior median.") }
            else { Text(empty) }
        }
    }

    private static func delta(_ row: PhaseComparison) -> String {
        row.difference == 0 ? "Level" : "\(abs(row.difference)) ms \(row.difference < 0 ? "faster" : "slower")"
    }
}

struct ArchivedMovement: View {
    let run: Run
    @State private var timing: TimingResult?
    @State private var ready = false
    var body: some View {
        Group {
            if ready { MovementDestination(folderName: run.folderName, timing: timing, demo: run.poseModelID.hasPrefix("synthetic")) }
            else { ProgressView("Opening movement review") }
        }.task(id: run.uuid) {
            if let name = run.folderName, let folder = try? RunFiles.folder(named: name) {
                timing = await Task.detached { (try? FieldTrialStore.load(StoredResult.self, name: "result.json", in: folder))?.timing }.value
            }
            ready = true
        }
    }
}
