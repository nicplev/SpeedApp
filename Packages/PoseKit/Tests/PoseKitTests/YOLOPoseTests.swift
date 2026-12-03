import CoreGraphics
import CoreImage
import CoreML
import CoreVideo
import Foundation
import SprintCore
import Testing
@testable import PoseKit

/// YOLO's output is read, and its crop drawn, without a model file: the
/// numbers a model would return are written by hand.
@Suite("YOLO pose")
struct YOLOPoseTests {
    static let points = YOLOPoseLayout.coco17.points.count

    /// One person in the end-to-end layout: box, score, class, then points.
    /// Point `i` sits at (100 + i, 200 + i) with confidence 0.9.
    static func endToEndRow(score: Float, offset: Float = 0) -> [Float] {
        var row: [Float] = [80, 150, 180, 400, score, 0]
        for index in 0..<points {
            row += [100 + Float(index) + offset, 200 + Float(index) + offset, 0.9]
        }
        return row
    }

    @Test("The stock layout has the points timing needs and no foot points")
    func layout() {
        let layout = YOLOPoseLayout.coco17
        #expect(layout.points.count == 17)
        #expect(layout.points[11] == .leftHip)
        #expect(layout.points[12] == .rightHip)
        #expect(layout.points[16] == .rightAnkle)
        #expect(layout.keypoints.isSuperset(of: [.leftHip, .rightHip, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle]))
        #expect(!layout.keypoints.contains(.leftHeel))
        #expect(!layout.keypoints.contains(.midHip))
    }

    @Test("A crop's fit into the model input can be undone")
    func letterboxMaths() {
        // 200 x 100 px of the frame into 640 x 640: 3.2 times, bars above and below.
        let box = Letterbox(region: CGRect(x: 1000, y: 400, width: 200, height: 100), inputWidth: 640, inputHeight: 640)
        #expect(abs(box.scale - 3.2) < 1e-9)
        #expect(abs(box.padX) < 1e-9)
        #expect(abs(box.padY - 160) < 1e-9)
        let centre = box.framePoint(x: 320, y: 320)
        #expect(abs(centre.x - 1100) < 1e-9)
        #expect(abs(centre.y - 450) < 1e-9)
        let corner = box.framePoint(x: 0, y: 160)
        #expect(abs(corner.x - 1000) < 1e-9)
        #expect(abs(corner.y - 400) < 1e-9)
    }

    @Test("End-to-end output: the most confident person is kept")
    func endToEnd() throws {
        // 300 rows as YOLO26 returns them, all empty but two.
        let width = 6 + 3 * Self.points
        var scalars = [Float](repeating: 0, count: 300 * width)
        scalars.replaceSubrange(0..<width, with: Self.endToEndRow(score: 0.6, offset: 50))
        scalars.replaceSubrange((7 * width)..<(8 * width), with: Self.endToEndRow(score: 0.9))

        let person = try #require(try YOLOPoseDecoder.bestPerson(
            scalars: scalars,
            shape: [1, 300, width],
            pointCount: Self.points,
            inputWidth: 640,
            inputHeight: 640,
            minimumScore: 0.25
        ))
        #expect(person.multiplePeople)
        #expect(abs(person.score - 0.9) < 1e-6)
        #expect(person.points.count == 17)
        #expect(person.points[11].x == 111)
        #expect(person.points[11].y == 211)

        // Back in the frame: the crop was 320 px square at (1000, 200), so
        // input pixels are twice frame pixels.
        let box = Letterbox(region: CGRect(x: 1000, y: 200, width: 320, height: 320), inputWidth: 640, inputHeight: 640)
        let keypoints = YOLOPoseDecoder.keypoints(of: person, layout: .coco17, letterbox: box)
        #expect(keypoints.count == 13)
        let leftHip = try #require(keypoints[.leftHip])
        #expect(abs(leftHip.position.x - 1055.5) < 1e-9)
        #expect(abs(leftHip.position.y - 305.5) < 1e-9)
        #expect(abs(leftHip.confidence - 0.9) < 1e-6)

        // The hip the timing uses is the middle of the two hips.
        let hip = try #require(PoseFrame(time: 0, keypoints: keypoints).hipCentre)
        #expect(abs(hip.position.x - 1055.75) < 1e-9)
    }

    @Test("Classic output: one column per candidate, the best one kept")
    func classic() throws {
        // 56 values for each of 8400 candidates, value-first as YOLO11 returns them.
        let fields = 5 + 3 * Self.points
        let candidates = 8400
        var scalars = [Float](repeating: 0, count: fields * candidates)
        func set(_ candidate: Int, _ field: Int, _ value: Float) {
            scalars[field * candidates + candidate] = value
        }
        for (candidate, score) in [(10, Float(0.4)), (4321, Float(0.8))] {
            set(candidate, 0, 130)
            set(candidate, 1, 275)
            set(candidate, 2, 100)
            set(candidate, 3, 250)
            set(candidate, 4, score)
            for index in 0..<Self.points {
                set(candidate, 5 + 3 * index, Float(candidate) / 100 + Float(index))
                set(candidate, 6 + 3 * index, 300)
                set(candidate, 7 + 3 * index, 0.7)
            }
        }
        let person = try #require(try YOLOPoseDecoder.bestPerson(
            scalars: scalars,
            shape: [1, fields, candidates],
            pointCount: Self.points,
            inputWidth: 640,
            inputHeight: 640,
            minimumScore: 0.25
        ))
        #expect(abs(person.score - 0.8) < 1e-6)
        #expect(abs(person.points[2].x - 45.21) < 1e-4)
        #expect(person.points[2].y == 300)
    }

    @Test("Nobody confident enough is nobody")
    func belowThreshold() throws {
        let person = try YOLOPoseDecoder.bestPerson(
            scalars: Self.endToEndRow(score: 0.1),
            shape: [1, 1, 6 + 3 * Self.points],
            pointCount: Self.points,
            inputWidth: 640,
            inputHeight: 640,
            minimumScore: 0.25
        )
        #expect(person == nil)
    }

    @Test("Positions given as fractions are turned into pixels")
    func fractions() throws {
        var row: [Float] = [0.1, 0.2, 0.3, 0.6, 0.9, 0]
        for _ in 0..<Self.points {
            row += [0.5, 0.25, 0.8]
        }
        let person = try #require(try YOLOPoseDecoder.bestPerson(
            scalars: row,
            shape: [1, 1, row.count],
            pointCount: Self.points,
            inputWidth: 640,
            inputHeight: 480,
            minimumScore: 0.25
        ))
        #expect(person.points[0].x == 320)
        #expect(person.points[0].y == 120)
    }

    @Test("An output that is not a pose output is refused")
    func wrongShape() {
        // A detection model: 84 values for each of 8400 candidates.
        #expect(throws: YOLOPoseError.self) {
            _ = try YOLOPoseDecoder.bestPerson(
                scalars: [Float](repeating: 0, count: 84 * 8400),
                shape: [1, 84, 8400],
                pointCount: Self.points,
                inputWidth: 640,
                inputHeight: 640,
                minimumScore: 0.25
            )
        }
    }

    @Test("The crop is drawn the right way up, in the right place, with grey bars")
    func rendering() throws {
        // A black 400 x 300 frame with a white block at x 250..<270, y 60..<80.
        let frame = try Self.frame(width: 400, height: 300) { x, y in
            (250..<270).contains(x) && (60..<80).contains(y) ? 255 : 0
        }
        // Look at 200 x 100 px from (200, 50). Into 640 x 640 that is 3.2
        // times, with 160 px bars above and below. The block lands at
        // x 160..<224, y 192..<256. Drawn upside down it would be at
        // y 384..<448.
        let box = Letterbox(region: CGRect(x: 200, y: 50, width: 200, height: 100), inputWidth: 640, inputHeight: 640)
        let picture = try LetterboxRenderer.render(frame, letterbox: box, context: CIContext())

        #expect(CVPixelBufferGetWidth(picture) == 640)
        #expect(CVPixelBufferGetHeight(picture) == 640)
        #expect(Self.green(picture, x: 192, y: 224) > 240)
        #expect(Self.green(picture, x: 192, y: 416) < 15)
        #expect(Self.green(picture, x: 150, y: 224) < 15)
        #expect(Self.green(picture, x: 234, y: 224) < 15)
        // The bars.
        #expect(abs(Self.green(picture, x: 320, y: 80) - 114) <= 2)
        #expect(abs(Self.green(picture, x: 320, y: 560) - 114) <= 2)

        // And back: the block's centre in the input is its centre in the frame.
        let centre = box.framePoint(x: 192, y: 224)
        #expect(abs(centre.x - 260) < 1e-9)
        #expect(abs(centre.y - 70) < 1e-9)
    }

    @Test("Shrinking the whole frame keeps things where they are")
    func renderingWholeFrame() throws {
        // A 1920 x 1080 frame with a white block 96 px square, centred at (1440, 270).
        let frame = try Self.frame(width: 1920, height: 1080) { x, y in
            (1392..<1488).contains(x) && (222..<318).contains(y) ? 255 : 0
        }
        let box = Letterbox(region: CGRect(x: 0, y: 0, width: 1920, height: 1080), inputWidth: 640, inputHeight: 640)
        let picture = try LetterboxRenderer.render(frame, letterbox: box, context: CIContext())
        // A third the size: centre at (480, 90 + 140), 32 px square.
        #expect(Self.green(picture, x: 480, y: 230) > 230)
        #expect(Self.green(picture, x: 480, y: 205) < 25)
        #expect(Self.green(picture, x: 480, y: 255) < 25)
        #expect(Self.green(picture, x: 455, y: 230) < 25)
        #expect(Self.green(picture, x: 505, y: 230) < 25)
    }

    @Test("Apple Vision is the default and YOLO is refused without a model file")
    func choice() {
        #expect(PoseModelChoice.allCases == [.appleVision, .yolo])
        #expect(PoseModelChoice.appleVision.isInstalled)
        #expect(PoseModelChoice.appleVision.modelID == "vision-2d")
        // The test bundle holds no model.
        #expect(!PoseModelChoice.yolo.isInstalled)
        #expect(throws: PoseModelUnavailable.self) {
            _ = try PoseModelChoice.yolo.makeEstimator()
        }
        #expect((try? PoseModelChoice.appleVision.makeEstimator())?.id == "vision-2d")
    }

    @Test("A model file is known by its name")
    func modelFile() throws {
        #expect(YOLOModelFile.isPoseModel(URL(fileURLWithPath: "/x/yolo26s-pose.mlpackage")))
        #expect(YOLOModelFile.isPoseModel(URL(fileURLWithPath: "/x/YOLO11n-pose.mlmodelc")))
        #expect(!YOLOModelFile.isPoseModel(URL(fileURLWithPath: "/x/yolo26n.mlpackage")))
        #expect(!YOLOModelFile.isPoseModel(URL(fileURLWithPath: "/x/rtmpose-m.mlpackage")))

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("posekit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(YOLOModelFile.find(in: folder) == nil)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("yolo26s-pose.mlpackage"), withIntermediateDirectories: true)
        let found = try #require(YOLOModelFile.find(in: folder))
        #expect(found.lastPathComponent == "yolo26s-pose.mlpackage")
        // Named after the file, which is how each run records its model.
        #expect(YOLOPoseEstimator(modelURL: found).id == "yolo26s-pose")
    }

    @Test("A missing model file is an error, not a silent empty pose")
    func missingModel() async throws {
        let estimator = YOLOPoseEstimator(modelURL: URL(fileURLWithPath: "/nonexistent/yolo26s-pose.mlmodelc"))
        await #expect(throws: (any Error).self) {
            try await estimator.prepare()
        }
    }

    @Test("A model output is read the same by the fast path and the slow one")
    func outputNumbers() throws {
        // 32-bit and packed: copied straight out.
        let fast = try MLMultiArray(shape: [1, 3, 4], dataType: .float32)
        for index in 0..<12 {
            fast[index] = NSNumber(value: Float(index) * 1.5)
        }
        let read = YOLOPoseEstimator.numbers(in: fast)
        #expect(read.shape == [1, 3, 4])
        #expect(read.scalars == (0..<12).map { Float($0) * 1.5 })
        // [0, 2, 1] is row 2, column 1.
        #expect(read.scalars[2 * 4 + 1] == fast[[0, 2, 1] as [NSNumber]].floatValue)

        // Anything else goes through Core ML's converter.
        let slow = try MLMultiArray(shape: [3, 4], dataType: .double)
        for index in 0..<12 {
            slow[index] = NSNumber(value: Double(index) * 1.5)
        }
        let converted = YOLOPoseEstimator.numbers(in: slow)
        #expect(converted.shape == [3, 4])
        #expect(converted.scalars == read.scalars)
    }

    // MARK: - Helpers

    /// A grey-level picture as a BGRA frame, rows counted from the top.
    static func frame(width: Int, height: Int, level: (Int, Int) -> UInt8) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]]
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &made)
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                let value = level(x, y)
                let pixel = base + y * stride + 4 * x
                pixel[0] = value
                pixel[1] = value
                pixel[2] = value
                pixel[3] = 255
            }
        }
        return buffer
    }

    /// The green level of one pixel, rows counted from the top.
    static func green(_ buffer: CVPixelBuffer, x: Int, y: Int) -> Int {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else {
            return -1
        }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        return Int(base.assumingMemoryBound(to: UInt8.self)[y * stride + 4 * x + 1])
    }
}
