import CryptoKit
import Foundation
import SprintCore
import SwiftData
import SwiftUI

struct PilotSummary: Encodable {
    struct Identity: Encodable {
        let id: String
        let name: String
    }

    struct Times: Encodable {
        var at5: Double?
        var at10: Double?
        var at20: Double?
    }

    struct FlyingSplits: Encodable {
        let fiveToTen: Double?
        let tenToTwenty: Double?
    }

    struct RunSummary: Encodable {
        let id: UUID
        let sessionID: UUID?
        let capturedAt: String
        let movement: Times
        let cameraFromZero: Times
        let cameraFlying: FlyingSplits
        let gateFromZero: Times
        let peakMPS: Double?
        let model: String
        let analysis: String
        let flags: [String]
        let demo: Bool
    }

    let version = 1
    let athlete: Identity
    let run: RunSummary?

    // The identifier of a saved SwiftData row survives edits and relaunches.
    // Hash it so local store identifiers and paths stay on the device.
    @MainActor static func identity(for athlete: Athlete) throws -> Identity {
        if let context = athlete.modelContext,
           context.insertedModelsArray.contains(where: { $0.persistentModelID == athlete.persistentModelID }) {
            try context.save()
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(athlete.persistentModelID)
        return Identity(id: SHA256.hash(data: bytes).map { String(format:"%02x",$0) }.joined(), name: athlete.name)
    }

    @MainActor static func makeRun(_ run: Run) throws -> RunSummary {
        var trial: FieldTrial?
        var gates = GateReadings()
        if let name = run.folderName {
            let folder = try RunFiles.folder(named:name)
            if FileManager.default.fileExists(atPath:folder.appendingPathComponent("trial.json").path) {
                let entry = try FieldTrialStore.load(FieldTrial.self,name:"trial.json",in:folder)
                guard entry.id == run.uuid else { throw CocoaError(.fileReadCorruptFile) }
                trial = entry
            }
            if FileManager.default.fileExists(atPath:folder.appendingPathComponent("gates.json").path) {
                gates = try FieldTrialStore.load(GateReadings.self,name:"gates.json",in:folder)
                guard gates.valid else { throw CocoaError(.fileReadCorruptFile) }
            }
        }
        return RunSummary(id:run.uuid, sessionID:run.session?.uuid, capturedAt:run.date.ISO8601Format(),
                          movement:Times(at5:run.split5,at10:run.split10,at20:run.split20),
                          cameraFromZero:Times(at5:trial?.interval(from:0,to:5),at10:trial?.interval(from:0,to:10),
                                               at20:trial?.interval(from:0,to:20)),
                          cameraFlying:FlyingSplits(fiveToTen:trial?.interval(from:5,to:10),
                                                    tenToTwenty:trial?.interval(from:10,to:20)),
                          gateFromZero:Times(at5:gates.at5,at10:gates.at10,at20:gates.at20),
                          peakMPS:run.topSpeed, model:run.poseModelID, analysis:run.analysisVersion,
                          flags:run.flagsRaw, demo:trial?.demo == true || run.poseModelID.hasPrefix("synthetic"))
    }
}

struct PilotUploadSection: View {
    let athlete: Athlete
    let connection: CoachConnection?
    @State private var confirm = false
    @State private var sending = false
    @State private var status: String?

    var body: some View {
        Section("Firebase pilot") {
            if let connection, connection.isFirebasePilot {
                Button(sending ? "Saving summaries…" : "Save athlete and run summaries") { confirm = true }
                    .disabled(sending)
                if let status { Text(status).font(.footnote) }
            } else {
                NavigationLink("Connect the Firebase pilot") { CoachConnectionSettings() }
            }
        }
        .alert("Save this athlete to Firebase?", isPresented:$confirm) {
            Button("Cancel",role:.cancel) {}
            Button("Save summaries") {
                guard let connection, !sending else { return }
                sending = true
                status = nil
                Task { @MainActor in
                    defer { sending = false }
                    var saved = 0
                    do {
                        let identity = try PilotSummary.identity(for:athlete)
                        let runs = athlete.runs.sorted { $0.date < $1.date }
                        if runs.isEmpty {
                            try await CoachService.save(PilotSummary(athlete:identity,run:nil),connection:connection)
                        }
                        for run in runs {
                            let summary = try PilotSummary.makeRun(run)
                            try await CoachService.save(PilotSummary(athlete:identity,run:summary),connection:connection)
                            saved += 1
                        }
                        status = "Saved athlete and \(saved) run summaries."
                    } catch {
                        status = "Saved \(saved) runs this time. \(error.localizedDescription)"
                    }
                }
            }
        } message: {
            Text("Save \(athlete.name), their run times, quality flags and gate comparisons to your coach account in Melbourne. Video, raw pose and notes stay on this device. Repeating a save updates the same records.")
        }
    }
}
