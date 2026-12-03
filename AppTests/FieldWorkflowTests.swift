import Foundation
import SprintCore
import SwiftData
import Testing
@testable import SprintApp

@MainActor
@Suite("Field-pilot coach workflow")
struct FieldWorkflowTests {
    private func calibrate(_ model: CaptureModel) async throws {
        try #require(model.isDemo)
        model.stage = .calibrate
        await model.takeStill()
        for mark in DemoScene.scene.marks() {
            model.addMark(atPixel: CGPoint(x: mark.pixel.x, y: mark.pixel.y))
        }
        model.acceptCalibration()
        #expect(model.stage == .run)
    }

    @Test("Freeze, calibrate, record, retain, pair, archive and save a simulator attempt")
    func fieldAttempt() async throws {
        let model = CaptureModel()
        try await calibrate(model)
        model.runDemo()
        for _ in 0..<180 where model.stage != .result {
            try await Task.sleep(for: .milliseconds(100))
        }
        let trial = try #require(model.trial)
        defer { RunFiles.remove(named: trial.id.uuidString) }
        #expect(trial.state == .review && trial.demo && trial.crossings.count == 4)
        let folder = try RunFiles.folder(named: trial.id.uuidString)
        for file in ["result.json", "pose.json", "calibration.json", "geometry.json", "marks.json", "calibration-still.png"] {
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path))
        }
        let gates = GateReadings(at5: 1.1, at10: 1.8, at20: 2.9)
        try FieldTrialStore.write(gates, name: "gates.json", in: folder)
        let entries = try FieldTrialStore.list().entries
        #expect(entries.first { $0.trial.id == trial.id }?.gates == gates)
        let zip = try FieldTrialStore.bundle(folder: folder)
        defer { try? FileManager.default.removeItem(at: zip) }
        #expect(try Data(contentsOf: zip).prefix(2) == Data([0x50,0x4b]))
        let run = try #require(model.makeRun())
        let upload = try PilotSummary.makeRun(run)
        #expect(upload.gateFromZero.at5 == gates.at5)
        #expect(upload.gateFromZero.at20 == gates.at20)
        #expect(upload.cameraFromZero.at5 == trial.interval(from:0,to:5))
        #expect(upload.cameraFlying.tenToTwenty == trial.interval(from:10,to:20))
        #expect(upload.movement.at5 == run.split5)
        let container = try ModelContainer(for: Athlete.self, Run.self, TestSession.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.insert(run)
        try container.mainContext.save()
        try model.markSaved()
        #expect(run.uuid == trial.id && !run.comparisonEligible)
        model.finish()
        // Simulate a crash between the SwiftData commit and the archive status write.
        try FieldTrialStore.write(trial, name: "trial.json", in: folder)
        try FieldTrialStore.saveRetained(trial, athlete: nil, context: container.mainContext)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Run>()) == 1)
        let recovered = try ModelContainer(for: Athlete.self, Run.self, TestSession.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try FieldTrialStore.saveRetained(trial, athlete: nil, context: recovered.mainContext)
        #expect(try recovered.mainContext.fetch(FetchDescriptor<Run>()).first?.uuid == trial.id)
        #expect(try FieldTrialStore.load(FieldTrial.self, name: "trial.json", in: folder).state == .saved)
    }

    @Test("Changing lane, profile or interrupting the session invalidates reuse")
    func geometry() async throws {
        let model = CaptureModel()
        try await calibrate(model)
        #expect(model.canReuseCalibration)
        model.laneWidth += 0.1
        #expect(!model.canReuseCalibration)
        model.laneWidth = DemoScene.scene.laneWidth
        model.profile = .speed
        #expect(!model.canReuseCalibration)
        model.invalidateCalibration()
        #expect(model.stage == .calibrate && !model.canReuseCalibration)
    }
    @Test("A displaced marker cannot be accepted on the coach path")
    func invalidFit() async throws {
        let model = CaptureModel()
        model.stage = .calibrate
        await model.takeStill()
        var marks = DemoScene.scene.marks()
        marks[2].pixel.x += 48
        for mark in marks { model.addMark(atPixel: CGPoint(x: mark.pixel.x, y: mark.pixel.y)) }
        model.acceptCalibration()
        #expect(model.calibrationCheck?.verdict != .good)
        #expect(model.stage == .calibrate && model.session == nil)
    }

}
