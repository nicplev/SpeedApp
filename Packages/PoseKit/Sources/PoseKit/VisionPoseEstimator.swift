import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import SprintCore
import Vision

/// Apple Vision 2D body pose (iOS 18 Swift API). Nineteen joints, no heel or
/// toe, so it supports timing, step and joint metrics but not the ankle and
/// foot section.
///
/// Not yet run on a device. Two things to confirm in Phase 0 with the debug
/// overlay: that joint positions come back relative to the region of interest
/// (this code assumes they do and converts them to full-frame pixels), and
/// which way up the frame arrives for each phone orientation.
public struct VisionPoseEstimator: PoseEstimator {
    public let id = "vision-2d"

    public let keypoints: Set<KeypointName> = [
        .nose, .neck,
        .leftShoulder, .rightShoulder,
        .leftElbow, .rightElbow,
        .leftWrist, .rightWrist,
        .leftHip, .rightHip, .midHip,
        .leftKnee, .rightKnee,
        .leftAnkle, .rightAnkle
    ]

    public init() {}

    public func estimate(in frame: CVPixelBuffer, region: CGRect, at time: CMTime) async throws -> PoseFrame {
        let size = CGSize(
            width: CGFloat(CVPixelBufferGetWidth(frame)),
            height: CGFloat(CVPixelBufferGetHeight(frame))
        )
        let seconds = CMTimeGetSeconds(time)
        guard size.width > 0, size.height > 0 else {
            return PoseFrame(time: seconds, keypoints: [:])
        }

        // Vision's normalised coordinates run 0 to 1 with the origin at the
        // bottom left, so the region is flipped vertically on the way in.
        let clipped = region.intersection(CGRect(origin: .zero, size: size))
        let lookIn = clipped.isNull || clipped.isEmpty ? CGRect(origin: .zero, size: size) : clipped
        let regionOfInterest = NormalizedRect(
            x: lookIn.minX / size.width,
            y: 1 - lookIn.maxY / size.height,
            width: lookIn.width / size.width,
            height: lookIn.height / size.height
        )

        var request = DetectHumanBodyPoseRequest()
        request.regionOfInterest = regionOfInterest
        let observations = try await request.perform(on: frame, orientation: nil)

        // One athlete at a time: keep the person the model is most sure about.
        var best: [HumanBodyPoseObservation.JointName: Joint] = [:]
        var bestConfidence: Float = -1
        for observation in observations {
            let joints = observation.allJoints(in: nil)
            let total = joints.values.reduce(Float(0)) { $0 + $1.confidence }
            if total > bestConfidence {
                bestConfidence = total
                best = joints
            }
        }

        var points: [KeypointName: Keypoint] = [:]
        for (name, joint) in best {
            guard let keypoint = Self.name(for: name), joint.confidence > 0 else {
                continue
            }
            let pixel = joint.location.toImageCoordinates(
                from: regionOfInterest,
                imageSize: size,
                origin: .upperLeft
            )
            points[keypoint] = Keypoint(
                position: Point2D(x: Double(pixel.x), y: Double(pixel.y)),
                confidence: Double(joint.confidence)
            )
        }
        return PoseFrame(time: seconds, keypoints: points)
    }

    private static func name(for joint: HumanBodyPoseObservation.JointName) -> KeypointName? {
        switch joint {
        case .nose: return .nose
        case .neck: return .neck
        case .leftShoulder: return .leftShoulder
        case .rightShoulder: return .rightShoulder
        case .leftElbow: return .leftElbow
        case .rightElbow: return .rightElbow
        case .leftWrist: return .leftWrist
        case .rightWrist: return .rightWrist
        case .leftHip: return .leftHip
        case .rightHip: return .rightHip
        case .root: return .midHip
        case .leftKnee: return .leftKnee
        case .rightKnee: return .rightKnee
        case .leftAnkle: return .leftAnkle
        case .rightAnkle: return .rightAnkle
        default: return nil
        }
    }
}
