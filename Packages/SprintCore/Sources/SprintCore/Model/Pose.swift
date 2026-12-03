import Foundation

/// Every body point any supported pose model can return. A model reports the
/// subset it supports, so a metric can check for heel and toe before it runs.
public enum KeypointName: String, Sendable, Codable, CaseIterable, Hashable {
    case nose, neck
    case leftShoulder, rightShoulder
    case leftElbow, rightElbow
    case leftWrist, rightWrist
    case leftHip, rightHip, midHip
    case leftKnee, rightKnee
    case leftAnkle, rightAnkle
    case leftHeel, rightHeel
    case leftBigToe, rightBigToe
    case leftSmallToe, rightSmallToe
}

public struct Keypoint: Sendable, Hashable, Codable {
    /// Position in full-frame pixels.
    public var position: Point2D
    /// 0 to 1, as reported by the pose model.
    public var confidence: Double

    public init(position: Point2D, confidence: Double) {
        self.position = position
        self.confidence = confidence
    }
}

/// The pose in one video frame.
public struct PoseFrame: Sendable, Hashable, Codable {
    /// Presentation time of the frame in seconds. Always taken from the
    /// frame's timestamp, never from a frame count.
    public var time: Double
    public var multiplePeople: Bool?
    public var keypoints: [KeypointName: Keypoint]

    public init(time: Double, keypoints: [KeypointName: Keypoint]) {
        self.time = time
        self.keypoints = keypoints
    }

    /// Hip centre: the model's own mid-hip point if it has one, otherwise the
    /// midpoint of the two hips. Confidence is the weaker of the two hips.
    public var hipCentre: Keypoint? {
        if let mid = keypoints[.midHip] {
            return mid
        }
        guard let left = keypoints[.leftHip], let right = keypoints[.rightHip] else {
            return nil
        }
        let position = Point2D(
            x: (left.position.x + right.position.x) / 2,
            y: (left.position.y + right.position.y) / 2
        )
        return Keypoint(position: position, confidence: min(left.confidence, right.confidence))
    }
}

/// Every frame of one run, from one pose model.
public struct PoseTrack: Sendable, Hashable, Codable {
    public var estimatorID: String
    public var imageWidth: Int
    public var imageHeight: Int
    public var frames: [PoseFrame]

    public init(estimatorID: String, imageWidth: Int, imageHeight: Int, frames: [PoseFrame]) {
        self.estimatorID = estimatorID
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.frames = frames
    }
}
