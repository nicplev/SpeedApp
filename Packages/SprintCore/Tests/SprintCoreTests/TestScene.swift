import Foundation
@testable import SprintCore

/// The synthetic scene shared by the tests. It now lives in the package as
/// `SyntheticScene.reference`, so the app's Simulator demo uses exactly the
/// scene the tests assert against. This wrapper keeps the tests' short names.
enum TestScene {
    static let scene = SyntheticScene.reference
    static let laneWidth = CalibrationLayout.trackLaneWidth

    static func project(along: Double, across: Double, up: Double, pitchDegrees: Double = 0) -> Point2D {
        scene.project(along: along, across: across, up: up, pitchDegrees: pitchDegrees)
    }

    static func marks(
        near: [Double] = CalibrationLayout.nearDistances,
        far: [Double] = CalibrationLayout.farDistances,
        pitchDegrees: Double = 0
    ) -> [CalibrationMark] {
        scene.marks(near: near, far: far, pitchDegrees: pitchDegrees)
    }

    static func runPosition(at time: Double, start: Double = 1.0) -> Double {
        scene.runPosition(at: time, start: start)
    }

    static func analyticCrossing(of distance: Double, start: Double = 1.0) -> Double {
        scene.analyticCrossing(of: distance, start: start)
    }

    static func noise(count: Int, amplitude: Double, seed: UInt64 = 20_261_202) -> [Double] {
        SyntheticScene.noise(count: count, amplitude: amplitude, seed: seed)
    }
}
