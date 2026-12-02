import Foundation
import SprintCore
import SwiftData

// On-device store. No account, no cloud. Every model lives inside a versioned
// schema so the store can be migrated when fields are added.

enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version {
        Schema.Version(1, 0, 0)
    }

    static var models: [any PersistentModel.Type] {
        [Athlete.self, TestSession.self, Run.self, StepRecord.self, SplitSummary.self]
    }

    @Model
    final class Athlete {
        var name: String
        /// Standing height in metres. Feeds the calibration sanity check.
        var heightM: Double?
        /// Leg length in metres. Gives step length relative to leg length.
        var legLengthM: Double?
        var bodyMassKg: Double?
        var dateOfBirth: Date?
        var notes: String
        var createdAt: Date
        /// The run every later run is compared with.
        var baselineRunID: UUID?

        @Relationship(deleteRule: .cascade, inverse: \Run.athlete)
        var runs: [Run] = []

        init(name: String) {
            self.name = name
            self.notes = ""
            self.createdAt = Date()
        }
    }

    /// The runs that share one tripod position and one calibration.
    @Model
    final class TestSession {
        /// Stable identifier, separate from the store's own.
        var uuid: UUID
        var date: Date
        var location: String
        var profileRaw: String
        var deviceModel: String
        /// The fitted calibration, encoded.
        var calibrationData: Data?
        /// The tapped markers, encoded, so a calibration can be re-fitted.
        var marksData: Data?
        var calibrationKindRaw: String
        var calibrationResidual: Double?

        @Relationship(deleteRule: .nullify, inverse: \Run.session)
        var runs: [Run] = []

        init(profile: CaptureProfile, deviceModel: String) {
            self.uuid = UUID()
            self.date = Date()
            self.location = ""
            self.profileRaw = profile.rawValue
            self.deviceModel = deviceModel
            self.calibrationKindRaw = CalibrationKind.none.rawValue
        }
    }

    @Model
    final class Run {
        /// Stable identifier, separate from the store's own.
        var uuid: UUID
        var date: Date
        var athlete: Athlete?
        var session: TestSession?

        var frameRate: Double
        var width: Int
        var height: Int
        var flagsRaw: [String]

        /// Start frame time on the clip's clock, in seconds.
        var startTime: Double?
        var split5: Double?
        var split10: Double?
        var split20: Double?
        var topSpeed: Double?
        var excludeFirstStep: Bool

        var formulaVersion: String
        var analysisVersion: String
        var poseModelID: String
        var contactDefinitionVersion: String

        /// Folder under Application Support/Runs holding video.mov and pose.json.
        var folderName: String?

        @Relationship(deleteRule: .cascade, inverse: \StepRecord.run)
        var steps: [StepRecord] = []

        @Relationship(deleteRule: .cascade, inverse: \SplitSummary.run)
        var splits: [SplitSummary] = []

        init(frameRate: Double, width: Int, height: Int) {
            self.uuid = UUID()
            self.date = Date()
            self.frameRate = frameRate
            self.width = width
            self.height = height
            self.flagsRaw = []
            self.excludeFirstStep = false
            self.formulaVersion = PSRFormula.version
            self.analysisVersion = ""
            self.poseModelID = ""
            self.contactDefinitionVersion = ContactDefinition.current.version
        }

        var flags: Set<RunFlag> {
            Set(flagsRaw.compactMap { RunFlag(rawValue: $0) })
        }
    }

    /// One row per step. Filled from Phase 2.
    @Model
    final class StepRecord {
        var run: Run?
        var number: Int
        var legRaw: String
        var touchdownTime: Double
        var toeOffTime: Double
        var footAlong: Double
        var hipAlongAtTouchdown: Double
        var confidence: Double
        /// True when the coach has corrected this step by hand.
        var edited: Bool

        init(number: Int, leg: Leg, touchdownTime: Double, toeOffTime: Double, footAlong: Double, hipAlongAtTouchdown: Double) {
            self.number = number
            self.legRaw = leg.rawValue
            self.touchdownTime = touchdownTime
            self.toeOffTime = toeOffTime
            self.footAlong = footAlong
            self.hipAlongAtTouchdown = hipAlongAtTouchdown
            self.confidence = 1
            self.edited = false
        }
    }

    /// One for 0 to 10 m and one for 10 to 20 m. Filled from Phase 5.
    @Model
    final class SplitSummary {
        var run: Run?
        var splitRaw: String
        var formulaVersion: String
        var economy: Int
        var projection: Int
        var switching: Int
        var reactivity: Int
        var strategyRaw: String
        var tradeOffMessage: String?

        init(split: SprintSplit, scores: SplitScores) {
            self.splitRaw = split.rawValue
            self.formulaVersion = scores.formulaVersion
            self.economy = scores.economy.score
            self.projection = scores.projection.score
            self.switching = scores.switching.score
            self.reactivity = scores.reactivity.score
            self.strategyRaw = scores.strategy.rawValue
        }
    }
}

typealias Athlete = SchemaV1.Athlete
typealias TestSession = SchemaV1.TestSession
typealias Run = SchemaV1.Run
typealias StepRecord = SchemaV1.StepRecord
typealias SplitSummary = SchemaV1.SplitSummary

enum SprintMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [SchemaV1.self]
    }

    static var stages: [MigrationStage] {
        []
    }
}

/// Where each run's files live on the device.
enum RunFiles {
    static func folder(named name: String) throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let folder = base.appendingPathComponent("Runs", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func video(in folder: URL) -> URL {
        folder.appendingPathComponent("video.mov")
    }

    static func pose(in folder: URL) -> URL {
        folder.appendingPathComponent("pose.json")
    }

    /// Start, splits, speed curve and recording quality, as last analysed.
    static func result(in folder: URL) -> URL {
        folder.appendingPathComponent("result.json")
    }

    /// Removes a run's files. Call when the run's record is deleted.
    static func remove(named name: String?) {
        guard let name, let folder = try? folder(named: name) else {
            return
        }
        try? FileManager.default.removeItem(at: folder)
    }

    /// The tapped calibration markers, so a run can be re-calibrated later.
    static func marks(in folder: URL) -> URL {
        folder.appendingPathComponent("marks.json")
    }
}
