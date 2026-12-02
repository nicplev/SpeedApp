import Foundation

/// The calibration a run was measured with. Picks the best fit the markers
/// allow and gives the rest of the pipeline one interface.
public enum LaneCalibration: Sendable, Hashable, Codable {
    case line(LineCalibration)
    case ground(GroundCalibration)

    /// Fits a ground calibration when there are markers on both lane lines,
    /// otherwise a single-line calibration from the near row.
    public static func fit(
        marks: [CalibrationMark],
        laneWidth: Double = CalibrationLayout.trackLaneWidth
    ) throws -> LaneCalibration {
        let far = marks.filter { $0.line == .far }
        let near = marks.filter { $0.line == .near }
        if far.count >= 2, near.count >= 2 {
            return .ground(try GroundCalibration.fit(marks: marks, laneWidth: laneWidth))
        }
        return .line(try LineCalibration.fit(marks: near))
    }

    public var kind: CalibrationKind {
        switch self {
        case .line: return .singleLine
        case .ground: return .ground
        }
    }

    public var laneWidth: Double? {
        switch self {
        case .line: return nil
        case .ground(let calibration): return calibration.laneWidth
        }
    }

    /// Where the athlete is assumed to run when no foot contact has measured
    /// it yet: the middle of the lane for a ground calibration.
    public var defaultAcross: Double {
        switch self {
        case .line: return 0
        case .ground(let calibration): return calibration.laneWidth / 2
        }
    }

    public var residuals: [Double] {
        switch self {
        case .line(let calibration): return calibration.residuals.map { abs($0) }
        case .ground(let calibration): return calibration.residuals
        }
    }

    public var maxResidual: Double {
        residuals.max() ?? 0
    }

    public var rmsResidual: Double {
        guard !residuals.isEmpty else {
            return 0
        }
        let sumOfSquares = residuals.reduce(0) { $0 + $1 * $1 }
        return (sumOfSquares / Double(residuals.count)).squareRoot()
    }

    /// True when the fit has spare markers to check itself against. A
    /// single-line fit through exactly three markers always shows zero
    /// residual, which says nothing about its accuracy.
    public var hasCheckMarks: Bool {
        switch self {
        case .line(let calibration): return calibration.markCount > 3
        case .ground(let calibration): return calibration.markCount > 4
        }
    }

    /// Metres down the lane for a body point at a horizontal pixel position.
    /// `across` is ignored by a single-line calibration.
    public func along(atPixelX pixelX: Double, across: Double? = nil) -> Double? {
        switch self {
        case .line(let calibration):
            return calibration.metres(atPixelX: pixelX)
        case .ground(let calibration):
            return calibration.along(atPixelX: pixelX, across: across ?? defaultAcross)
        }
    }

    /// Ground position of a planted foot. A single-line calibration cannot
    /// measure the lateral position, so it reports 0 across.
    public func groundPoint(atPixel pixel: Point2D) -> GroundPoint? {
        switch self {
        case .line(let calibration):
            return GroundPoint(along: calibration.metres(atPixelX: pixel.x), across: 0)
        case .ground(let calibration):
            return calibration.groundPoint(atPixel: pixel)
        }
    }

    public func pixelsPerMetre(atPixelX pixelX: Double, across: Double? = nil) -> Double? {
        switch self {
        case .line(let calibration):
            return calibration.pixelsPerMetre(atPixelX: pixelX)
        case .ground(let calibration):
            let lateral = across ?? defaultAcross
            guard let distance = calibration.along(atPixelX: pixelX, across: lateral) else {
                return nil
            }
            return calibration.pixelsPerMetre(along: distance, across: lateral)
        }
    }

    /// Height above the ground, in metres, of a body point in the frame.
    public func height(ofPixel pixel: Point2D, across: Double? = nil) -> Double? {
        switch self {
        case .line(let calibration):
            guard let scale = calibration.pixelsPerMetre(atPixelX: pixel.x) else {
                return nil
            }
            return (calibration.groundPixelY(atPixelX: pixel.x) - pixel.y) / scale
        case .ground(let calibration):
            return calibration.height(ofPixel: pixel, across: across ?? defaultAcross)
        }
    }

    /// Where a point on the ground appears in the frame. A single-line
    /// calibration only knows its own line, so `across` is ignored there.
    public func groundPixel(along metres: Double, across: Double? = nil) -> Point2D? {
        switch self {
        case .line(let calibration):
            guard let x = calibration.pixelX(atMetres: metres) else {
                return nil
            }
            return Point2D(x: x, y: calibration.groundPixelY(atPixelX: x))
        case .ground(let calibration):
            return calibration.pixel(at: GroundPoint(along: metres, across: across ?? defaultAcross))
        }
    }

    /// The two ends of a line across the lane at a distance, for drawing the
    /// split lines over the picture. With both lane lines calibrated it runs
    /// from one to the other on the ground. With one row it is an upright
    /// tick, one metre tall, standing on the marker line.
    public func splitLine(atMetres metres: Double) -> (from: Point2D, to: Point2D)? {
        switch self {
        case .line(let calibration):
            guard let foot = groundPixel(along: metres),
                  let scale = calibration.pixelsPerMetre(atPixelX: foot.x) else {
                return nil
            }
            return (foot, Point2D(x: foot.x, y: foot.y - scale))
        case .ground(let calibration):
            guard let width = laneWidth,
                  let near = calibration.pixel(at: GroundPoint(along: metres, across: 0)),
                  let far = calibration.pixel(at: GroundPoint(along: metres, across: width)) else {
                return nil
            }
            return (near, far)
        }
    }

    /// Horizontal pixel position of a distance down the lane, for drawing
    /// split lines over the video.
    public func pixelX(atMetres metres: Double, across: Double? = nil) -> Double? {
        switch self {
        case .line(let calibration):
            return calibration.pixelX(atMetres: metres)
        case .ground(let calibration):
            let ground = GroundPoint(along: metres, across: across ?? defaultAcross)
            return calibration.pixel(at: ground)?.x
        }
    }
}

/// What the capture screen says about a fit.
public struct CalibrationCheck: Sendable, Hashable {
    public enum Verdict: Sendable, Hashable {
        case good
        /// The fit has no spare markers, so it cannot check itself.
        case unchecked
        /// One or more markers sit too far from the fit. Ask for a re-tap.
        case retap(worstMarkIndex: Int)
    }

    public let verdict: Verdict
    public let maxResidual: Double

    /// `tolerance` is the largest acceptable marker error in metres. The
    /// default of 5 cm is a draft value to tune on real sessions in Phase 0.
    public init(_ calibration: LaneCalibration, tolerance: Double = 0.05) {
        let residuals = calibration.residuals
        let worstValue = residuals.max() ?? 0
        maxResidual = worstValue
        if !calibration.hasCheckMarks {
            verdict = .unchecked
        } else if worstValue > tolerance, let worst = residuals.firstIndex(of: worstValue) {
            verdict = .retap(worstMarkIndex: worst)
        } else {
            verdict = .good
        }
    }
}
