import CoreGraphics
import Foundation
import SprintCore

/// Which body point each of a YOLO pose model's outputs is, in the model's
/// own order. A nil entry is a point the app has no use for.
public struct YOLOPoseLayout: Sendable, Hashable {
    public let points: [KeypointName?]

    public init(points: [KeypointName?]) {
        self.points = points
    }

    /// The seventeen COCO points every stock Ultralytics pose model returns.
    /// Eyes and ears are skipped. There is no neck, mid-hip, heel or toe.
    public static let coco17 = YOLOPoseLayout(points: [
        .nose, nil, nil, nil, nil,
        .leftShoulder, .rightShoulder,
        .leftElbow, .rightElbow,
        .leftWrist, .rightWrist,
        .leftHip, .rightHip,
        .leftKnee, .rightKnee,
        .leftAnkle, .rightAnkle
    ])

    public var keypoints: Set<KeypointName> {
        Set(points.compactMap { $0 })
    }
}

/// How a region of the frame was fitted into the model's input: scaled to
/// fit, centred, with grey bars filling what is left. Kept so the model's
/// answers can be put back into full-frame pixels.
struct Letterbox: Sendable, Hashable {
    /// The part of the frame shown to the model, in full-frame pixels with
    /// the origin at the top left.
    let region: CGRect
    let inputWidth: Double
    let inputHeight: Double

    var scale: Double {
        min(inputWidth / Double(region.width), inputHeight / Double(region.height))
    }

    var padX: Double {
        (inputWidth - Double(region.width) * scale) / 2
    }

    var padY: Double {
        (inputHeight - Double(region.height) * scale) / 2
    }

    /// A point in the model's input, as a point in the full frame.
    func framePoint(x: Double, y: Double) -> Point2D {
        Point2D(
            x: (x - padX) / scale + Double(region.minX),
            y: (y - padY) / scale + Double(region.minY)
        )
    }
}

public enum YOLOPoseError: Error, CustomStringConvertible, LocalizedError {
    case noImageInput
    case unexpectedOutput(shapes: [[Int]], points: Int)
    case cannotMakeBuffer

    public var description: String {
        switch self {
        case .noImageInput:
            return "The YOLO model does not take a picture as its input. Export it with format=coreml."
        case let .unexpectedOutput(shapes, points):
            return "The YOLO model's output \(shapes) is not a pose output for \(points) points. Is it a -pose model?"
        case .cannotMakeBuffer:
            return "Could not make the picture the YOLO model reads."
        }
    }

    public var errorDescription: String? {
        description
    }
}

/// Reads the raw numbers a YOLO pose model returns.
///
/// Two layouts are understood, told apart by their size:
///
/// - End to end (YOLO26, YOLOv10): one row per person, already filtered.
///   `x1 y1 x2 y2 score class`, then `x y confidence` for each point.
/// - Classic (YOLO11, YOLOv8): one column per candidate, thousands of them.
///   `cx cy w h score`, then `x y confidence` for each point.
///
/// Positions are in the model's input pixels. Only the single most confident
/// person is kept, which also makes the classic layout's overlap filter
/// unnecessary.
enum YOLOPoseDecoder {
    struct Person: Equatable {
        var score: Double
        var multiplePeople = false
        /// `x y confidence` per point, in input pixels.
        var points: [(x: Double, y: Double, confidence: Double)]

        static func == (lhs: Person, rhs: Person) -> Bool {
            lhs.score == rhs.score && lhs.multiplePeople == rhs.multiplePeople
                && lhs.points.count == rhs.points.count
                && zip(lhs.points, rhs.points).allSatisfy { $0.x == $1.x && $0.y == $1.y && $0.confidence == $1.confidence }
        }
    }

    /// The most confident person, or nil if nobody scores `minimumScore`.
    /// Throws when the numbers are not a pose output for `pointCount` points.
    static func bestPerson(
        scalars: [Float],
        shape: [Int],
        pointCount: Int,
        inputWidth: Double,
        inputHeight: Double,
        minimumScore: Double
    ) throws -> Person? {
        let endToEndWidth = 6 + 3 * pointCount
        let classicWidth = 5 + 3 * pointCount

        // Drop the batch dimension and any other dimension of one. A single
        // row is left with one dimension.
        let dims = shape.filter { $0 != 1 }
        let rows: Int
        let columns: Int
        switch dims.count {
        case 1:
            rows = 1
            columns = dims[0]
        case 2:
            rows = dims[0]
            columns = dims[1]
        default:
            throw YOLOPoseError.unexpectedOutput(shapes: [shape], points: pointCount)
        }
        guard rows * columns == scalars.count else {
            throw YOLOPoseError.unexpectedOutput(shapes: [shape], points: pointCount)
        }

        // `value(candidate, field)`, whichever way round the numbers are.
        let count: Int
        let firstPoint: Int
        let value: (Int, Int) -> Double
        if columns == endToEndWidth {
            count = rows
            firstPoint = 6
            value = { Double(scalars[$0 * columns + $1]) }
        } else if rows == classicWidth {
            count = columns
            firstPoint = 5
            value = { Double(scalars[$1 * columns + $0]) }
        } else if columns == classicWidth {
            count = rows
            firstPoint = 5
            value = { Double(scalars[$0 * columns + $1]) }
        } else if rows == endToEndWidth {
            count = columns
            firstPoint = 6
            value = { Double(scalars[$1 * columns + $0]) }
        } else {
            throw YOLOPoseError.unexpectedOutput(shapes: [shape], points: pointCount)
        }

        var best = -1
        var bestScore = minimumScore
        for candidate in 0..<count {
            let score = value(candidate, 4)
            if score >= bestScore {
                bestScore = score
                best = candidate
            }
        }
        guard best >= 0 else {
            return nil
        }

        // Some exports give positions as fractions of the input. A real
        // person is never under two pixels across, so the test is safe.
        let extent = max(abs(value(best, 2)), abs(value(best, 3)))
        let scaleX = extent <= 1.5 ? inputWidth : 1
        let scaleY = extent <= 1.5 ? inputHeight : 1

        var points: [(x: Double, y: Double, confidence: Double)] = []
        points.reserveCapacity(pointCount)
        for index in 0..<pointCount {
            let field = firstPoint + 3 * index
            points.append((
                x: value(best, field) * scaleX,
                y: value(best, field + 1) * scaleY,
                confidence: min(1, max(0, value(best, field + 2)))
            ))
        }
        // End-to-end rows are already suppressed. Classic exports can have
        // many overlapping candidates for the same person.
        func box(_ i: Int) -> CGRect {
            let x = value(i, 0), y = value(i, 1), w = value(i, 2), h = value(i, 3)
            if firstPoint == 6 { return CGRect(x: x, y: y, width: w-x, height: h-y) }
            return CGRect(x: x-w/2, y: y-h/2, width: w, height: h)
        }
        let selected = box(best)
        let ambiguous = (0..<count).contains { i in
            guard i != best, value(i, 4) >= minimumScore else { return false }
            if firstPoint == 6 { return true }
            let other = box(i)
            let overlap = selected.intersection(other)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            let union = selected.width * selected.height + other.width * other.height - area
            return union <= 0 || area / union < 0.5
        }
        return Person(score: bestScore, multiplePeople: ambiguous, points: points)
    }

    /// A decoded person as the app's own keypoints, in full-frame pixels.
    static func keypoints(
        of person: Person,
        layout: YOLOPoseLayout,
        letterbox: Letterbox
    ) -> [KeypointName: Keypoint] {
        var result: [KeypointName: Keypoint] = [:]
        for (name, point) in zip(layout.points, person.points) {
            guard let name, point.confidence > 0 else {
                continue
            }
            result[name] = Keypoint(
                position: letterbox.framePoint(x: point.x, y: point.y),
                confidence: point.confidence
            )
        }
        return result
    }
}
