import Foundation

/// Which pose model analyses a run. The choice is kept in the app's settings
/// and the model's own name is stored with every run, so two runs can always
/// be told apart by the model that measured them.
public enum PoseModelChoice: String, CaseIterable, Sendable, Codable, Identifiable {
    case appleVision = "vision"
    case yolo = "yolo"

    /// The settings key the choice is kept under.
    public static let defaultsKey = "poseModelChoice"

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .appleVision: return "Apple Vision"
        case .yolo: return "YOLO"
        }
    }

    /// The choice in settings. Apple Vision until another is picked.
    public static var current: PoseModelChoice {
        get {
            UserDefaults.standard.string(forKey: defaultsKey).flatMap(PoseModelChoice.init(rawValue:)) ?? .appleVision
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }

    /// Whether this model can be used in this build. Apple Vision always
    /// can. YOLO can once a model file has been built into the app.
    public var isInstalled: Bool {
        switch self {
        case .appleVision: return true
        case .yolo: return YOLOModelFile.bundled() != nil
        }
    }

    /// The name stored with a run measured by this choice, when it is known
    /// without loading anything.
    public var modelID: String? {
        switch self {
        case .appleVision: return VisionPoseEstimator().id
        case .yolo: return YOLOModelFile.bundled().map { $0.deletingPathExtension().lastPathComponent.lowercased() }
        }
    }

    /// The pose model for this choice. Throws if YOLO is chosen and no model
    /// file is in the app, so a run is never quietly measured by a different
    /// model from the one picked.
    public func makeEstimator() throws -> any PoseEstimator {
        switch self {
        case .appleVision:
            return VisionPoseEstimator()
        case .yolo:
            guard let url = YOLOModelFile.bundled() else {
                throw PoseModelUnavailable(choice: self)
            }
            return YOLOModelFile.estimator(at: url)
        }
    }
}

public struct PoseModelUnavailable: Error, LocalizedError, CustomStringConvertible {
    public let choice: PoseModelChoice

    public var description: String {
        "\(choice.title) is chosen in Settings but no \(choice.title) model is built into the app. Choose Apple Vision, or add the model and build again."
    }

    public var errorDescription: String? {
        description
    }
}

/// Finds the YOLO pose model file.
///
/// In the app it is a resource: put an exported `yolo…-pose.mlpackage` in
/// `App/Resources` and Xcode compiles it into the app. On the Mac the bench
/// is given a path, or finds the same file in the repository.
public enum YOLOModelFile {
    /// The model built into an app, or nil if there is none.
    public static func bundled(in bundle: Bundle = .main) -> URL? {
        let compiled = bundle.urls(forResourcesWithExtension: "mlmodelc", subdirectory: nil) ?? []
        let packages = bundle.urls(forResourcesWithExtension: "mlpackage", subdirectory: nil) ?? []
        return pick(from: compiled) ?? pick(from: packages)
    }

    /// A model file in a folder, or nil if there is none.
    public static func find(in folder: URL) -> URL? {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return pick(from: contents.filter { $0.pathExtension == "mlmodelc" })
            ?? pick(from: contents.filter { $0.pathExtension == "mlpackage" })
    }

    /// Whether a file's name says it is a YOLO pose model.
    public static func isPoseModel(_ url: URL) -> Bool {
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        return name.hasPrefix("yolo") && name.contains("pose")
    }

    private static func pick(from urls: [URL]) -> URL? {
        urls.filter(isPoseModel).min { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// One estimator per model file, so the live look and the analysis share
    /// one loaded model.
    public static func estimator(at url: URL) -> YOLOPoseEstimator {
        lock.withLock {
            if let made = made[url] {
                return made
            }
            let estimator = YOLOPoseEstimator(modelURL: url)
            made[url] = estimator
            return estimator
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: [URL: YOLOPoseEstimator] = [:]
}
