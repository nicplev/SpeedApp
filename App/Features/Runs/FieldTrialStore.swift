import Foundation
import SprintCore
import SwiftUI
import SwiftData
import UniformTypeIdentifiers

enum FieldTrialStore {
    static func write<T: Encodable>(_ item: T, name: String, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(item).write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    static func load<T: Decodable>(_ type: T.Type, name: String, in folder: URL) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: folder.appendingPathComponent(name)))
    }

    @MainActor static func historyCSV(_ runs: [Run]) -> String {
        var rows = ["run_id,session_id,date_utc,athlete,analysis,pose_model,flags,conditions,movement_5_s,movement_10_s,movement_20_s,peak_mps,cue,feel,note"]
        for run in runs {
            let text = TrialCSV.textField
            var row = [run.uuid.uuidString, run.session?.uuid.uuidString ?? "", run.date.ISO8601Format(),
                       text(run.athlete?.name ?? "Guest"), text(run.analysisVersion), text(run.poseModelID),
                       text(run.flagsRaw.sorted().joined(separator: "|")), text(run.conditions.summary)]
            row += [run.split5, run.split10, run.split20, run.topSpeed].map(TrialCSV.number)
            row += [text(run.cue ?? ""), text(run.feel?.rawValue ?? ""), text(run.note ?? "")]
            rows.append(row.joined(separator: ","))
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }

    struct Listing {
        var entries: [TrialCSV.Entry] = []
        var unreadable: [String] = []
    }

    static func list() throws -> Listing {
        let fm = FileManager.default
        let root = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Runs")
        guard fm.fileExists(atPath: root.path) else { return Listing() }
        var listing = Listing()
        for folder in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            guard fm.fileExists(atPath: folder.appendingPathComponent("trial.json").path) else { continue }
            do {
                let trial = try load(FieldTrial.self, name: "trial.json", in: folder)
                guard UUID(uuidString: folder.lastPathComponent) == trial.id else { throw CocoaError(.fileReadCorruptFile) }
                let gates = fm.fileExists(atPath: folder.appendingPathComponent("gates.json").path)
                    ? try load(GateReadings.self, name: "gates.json", in: folder) : GateReadings()
                guard gates.valid else { throw CocoaError(.fileReadCorruptFile) }
                listing.entries.append((trial, gates))
            } catch { listing.unreadable.append(folder.lastPathComponent) }
        }
        listing.entries.sort { $0.trial.date > $1.trial.date }
        return listing
    }

    /// A single interrupted save can leave the SwiftData row committed and the manifest pending.
    /// Reconcile by the original attempt ID so recovery is safe to repeat.
    @MainActor static func saveRetained(_ trial: FieldTrial, athlete: Athlete?, context: ModelContext) throws {
        guard trial.state == .review else { throw CocoaError(.fileReadCorruptFile) }
        let folder = try RunFiles.folder(named: trial.id.uuidString)
        let id = trial.id
        let matching = try context.fetch(FetchDescriptor<Run>(predicate: #Predicate { $0.uuid == id }))
        if matching.isEmpty {
            let evidence = try load(StoredResult.self, name: "result.json", in: folder)
            let geometry = try load(CalibrationGeometry.self, name: "geometry.json", in: folder)
            let sessionID = trial.sessionID
            let sessions = try context.fetch(FetchDescriptor<TestSession>(predicate: #Predicate { $0.uuid == sessionID }))
            let session: TestSession
            if let existing = sessions.first { session = existing }
            else {
                let fit = try load(LaneCalibration.self, name: "calibration.json", in: folder)
                session = TestSession(profile: trial.profile, deviceModel: trial.deviceModel ?? "Unknown")
                session.uuid = sessionID
                session.date = trial.date
                session.calibrationKindRaw = fit.kind.rawValue
                session.calibrationResidual = CalibrationCheck(fit).maxResidual
                session.calibrationData = try Data(contentsOf: folder.appendingPathComponent("calibration.json"))
                session.marksData = try Data(contentsOf: folder.appendingPathComponent("marks.json"))
            }
            let run = Run(frameRate: evidence.timing.frameRate, width: geometry.width, height: geometry.height)
            run.uuid = id
            run.date = trial.date
            run.session = session
            run.athlete = athlete
            run.folderName = id.uuidString
            run.flagsRaw = trial.flags
            run.startTime = trial.startPTS
            run.split5 = evidence.timing.splits.at5
            run.split10 = evidence.timing.splits.at10
            run.split20 = evidence.timing.splits.at20
            run.topSpeed = trial.peakMPS
            run.analysisVersion = trial.analysis
            run.poseModelID = trial.model
            run.conditions = trial.conditions
            run.cue = trial.cue
            run.feel = trial.feel
            run.note = trial.coachNote
            context.insert(run)
        }
        try context.save()
        var saved = trial
        saved.state = .saved
        try write(saved, name: "trial.json", in: folder)
    }

    static func bundle(folder: URL) throws -> URL {
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { zipped in
            do { try FileManager.default.copyItem(at: zipped, to: dest) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError as NSError? { throw error }
        return dest
    }
}

struct CSVFile: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    let text: String
    init(_ text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let value = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
        text = value
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
