import CoreGraphics
import CoreImage
import CoreML
import CoreMedia
import CoreVideo
import Foundation
import SprintCore

/// An Ultralytics YOLO pose model, run through Core ML.
///
/// Works with any `-pose` model exported with `format=coreml`: YOLO26's
/// end-to-end output and the older YOLO11 and YOLOv8 output are both read.
/// The stock models return the seventeen COCO points, so like Apple Vision
/// they have no heel or toe. A model trained with more points can be used by
/// passing its own `layout`.
///
/// The model file is loaded the first time it is needed, not when this is
/// made, so making one never holds up the screen.
///
/// Licence: Ultralytics models are AGPL-3.0. Testing on your own devices is
/// fine. An app sold or given to others with one inside needs their
/// Enterprise licence.
///
/// Run on the Mac with `yolo26s-pose`: its points land within about a pixel
/// of Ultralytics' own, at about 10 ms a frame on an M4 Pro. Not yet run on a
/// phone.
public final class YOLOPoseEstimator: PoseEstimator, @unchecked Sendable {
    public let id: String
    public let keypoints: Set<KeypointName>

    /// A person scoring below this counts as nobody.
    public let minimumScore: Double

    private let layout: YOLOPoseLayout
    private let store: ModelStore
    private let context = CIContext(options: [.cacheIntermediates: false])

    /// - Parameters:
    ///   - modelURL: a compiled model (`.mlmodelc`, as found inside an app)
    ///     or an exported one (`.mlpackage`, compiled here on first use).
    ///   - id: stored with every run. Defaults to the file's name, which for
    ///     an Ultralytics export is the model's, for example `yolo26s-pose`.
    public init(
        modelURL: URL,
        id: String? = nil,
        layout: YOLOPoseLayout = .coco17,
        minimumScore: Double = 0.25
    ) {
        self.id = id ?? modelURL.deletingPathExtension().lastPathComponent.lowercased()
        self.layout = layout
        self.keypoints = layout.keypoints
        self.minimumScore = minimumScore
        self.store = ModelStore(url: modelURL)
    }

    /// Loads the model now, so the first frame is not the slow one. Throws if
    /// the file is missing or is not a model that takes a picture.
    public func prepare() async throws {
        _ = try await store.loaded()
    }

    public func estimate(in frame: CVPixelBuffer, region: CGRect, at time: CMTime) async throws -> PoseFrame {
        let seconds = CMTimeGetSeconds(time)
        let size = CGSize(
            width: CGFloat(CVPixelBufferGetWidth(frame)),
            height: CGFloat(CVPixelBufferGetHeight(frame))
        )
        guard size.width > 0, size.height > 0 else {
            return PoseFrame(time: seconds, keypoints: [:])
        }
        let model = try await store.loaded()

        let whole = CGRect(origin: .zero, size: size)
        let clipped = region.intersection(whole)
        let letterbox = Letterbox(
            region: clipped.isNull || clipped.width < 1 || clipped.height < 1 ? whole : clipped,
            inputWidth: Double(model.inputWidth),
            inputHeight: Double(model.inputHeight)
        )
        let picture = try LetterboxRenderer.render(frame, letterbox: letterbox, context: context)

        let input = try MLDictionaryFeatureProvider(dictionary: [
            model.inputName: MLFeatureValue(pixelBuffer: picture)
        ])
        let output = try await model.model.prediction(from: input)

        // The pose output is whichever one has the right size.
        var shapes: [[Int]] = []
        for name in output.featureNames.sorted() {
            guard let array = output.featureValue(for: name)?.multiArrayValue else {
                continue
            }
            let (scalars, shape) = Self.numbers(in: array)
            shapes.append(shape)
            do {
                let person = try YOLOPoseDecoder.bestPerson(
                    scalars: scalars,
                    shape: shape,
                    pointCount: layout.points.count,
                    inputWidth: letterbox.inputWidth,
                    inputHeight: letterbox.inputHeight,
                    minimumScore: minimumScore
                )
                guard let person else {
                    return PoseFrame(time: seconds, keypoints: [:])
                }
                if person.multiplePeople {
                    var frame = PoseFrame(time: seconds, keypoints: [:])
                    frame.multiplePeople = true
                    return frame
                }
                return PoseFrame(
                    time: seconds,
                    keypoints: YOLOPoseDecoder.keypoints(of: person, layout: layout, letterbox: letterbox)
                )
            } catch YOLOPoseError.unexpectedOutput {
                continue
            }
        }
        throw YOLOPoseError.unexpectedOutput(shapes: shapes, points: layout.points.count)
    }
}

extension YOLOPoseEstimator {
    /// A model output as plain numbers, in row order.
    ///
    /// The usual case, 32-bit numbers stored without gaps, is copied
    /// straight out. Core ML's own converter handles anything else, but it
    /// is slow enough to matter on every frame: 20 ms here against 0.1 ms.
    static func numbers(in array: MLMultiArray) -> (scalars: [Float], shape: [Int]) {
        let shape = array.shape.map { $0.intValue }
        var packed = array.dataType == .float32
        var step = 1
        for (size, stride) in zip(shape, array.strides.map { $0.intValue }).reversed() {
            packed = packed && stride == step
            step *= size
        }
        if packed {
            let scalars = array.withUnsafeBufferPointer(ofType: Float.self) { Array($0.prefix(step)) }
            if scalars.count == step {
                return (scalars, shape)
            }
        }
        let converted = MLShapedArray<Float>(converting: array)
        return (converted.scalars, converted.shape)
    }
}

/// A loaded model and what it wants to be given.
private struct LoadedModel: @unchecked Sendable {
    let model: MLModel
    let inputName: String
    let inputWidth: Int
    let inputHeight: Int
}

/// Loads the model once, however many frames ask for it at the same moment.
private actor ModelStore {
    private let url: URL
    private var task: Task<LoadedModel, Error>?

    init(url: URL) {
        self.url = url
    }

    func loaded() async throws -> LoadedModel {
        if let task {
            return try await task.value
        }
        let url = self.url
        let task = Task<LoadedModel, Error> {
            let compiled = try await Self.compiledURL(for: url)
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .all
            let model = try await MLModel.load(contentsOf: compiled, configuration: configuration)
            for (name, input) in model.modelDescription.inputDescriptionsByName.sorted(by: { $0.key < $1.key }) {
                if input.type == .image, let constraint = input.imageConstraint {
                    return LoadedModel(
                        model: model,
                        inputName: name,
                        inputWidth: constraint.pixelsWide,
                        inputHeight: constraint.pixelsHigh
                    )
                }
            }
            throw YOLOPoseError.noImageInput
        }
        self.task = task
        do {
            return try await task.value
        } catch {
            // Let a later call try again, for example once the file is there.
            self.task = nil
            throw error
        }
    }

    /// An app holds its models already compiled. On the Mac a bench is handed
    /// the exported package, which is compiled once and kept in the caches
    /// folder until the package changes.
    private static func compiledURL(for url: URL) async throws -> URL {
        if url.pathExtension.lowercased() == "mlmodelc" {
            return url
        }
        let files = FileManager.default
        let modified = (try? files.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil
        let stamp = Int(modified?.timeIntervalSince1970 ?? 0)
        let folder = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("PoseKit", isDirectory: true)
        let kept = folder.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent)-\(stamp).mlmodelc")
        if files.fileExists(atPath: kept.path) {
            return kept
        }
        let fresh = try await MLModel.compileModel(at: url)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try files.moveItem(at: fresh, to: kept)
            return kept
        } catch {
            // Could not keep it; use it where the compiler left it.
            return files.fileExists(atPath: kept.path) ? kept : fresh
        }
    }
}

/// Draws a region of a frame into the model's input: scaled to fit, centred,
/// grey where the region does not reach.
enum LetterboxRenderer {
    static func render(_ frame: CVPixelBuffer, letterbox: Letterbox, context: CIContext) throws -> CVPixelBuffer {
        let width = Int(letterbox.inputWidth)
        let height = Int(letterbox.inputHeight)
        var made: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
            kCVPixelBufferCGImageCompatibilityKey: true
        ]
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &made)
        guard let output = made else {
            throw YOLOPoseError.cannotMakeBuffer
        }

        // Core Image counts rows from the bottom; the app counts from the top.
        let frameHeight = CGFloat(CVPixelBufferGetHeight(frame))
        let region = letterbox.region
        let crop = CGRect(x: region.minX, y: frameHeight - region.maxY, width: region.width, height: region.height)
        let scale = CGFloat(letterbox.scale)

        var picture = CIImage(cvPixelBuffer: frame)
            .cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        if scale < 0.5 {
            // Shrinking a lot, as when the whole frame is searched: average
            // properly, or a small athlete breaks up.
            picture = picture.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: scale,
                kCIInputAspectRatioKey: 1.0
            ])
        } else {
            picture = picture.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        // Centred, so the bars are the same top and bottom.
        picture = picture.transformed(by: CGAffineTransform(
            translationX: CGFloat(letterbox.padX) - picture.extent.minX,
            y: CGFloat(letterbox.padY) - picture.extent.minY
        ))

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let grey = CIImage(color: CIColor(red: 114.0 / 255, green: 114.0 / 255, blue: 114.0 / 255)).cropped(to: bounds)
        context.render(
            picture.composited(over: grey),
            to: output,
            bounds: bounds,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        )
        return output
    }
}
