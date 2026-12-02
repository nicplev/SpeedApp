import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import SprintCore

/// The one abstraction every pose model sits behind. The analysis never
/// knows which model produced a `PoseFrame`; it only checks which keypoints
/// the model supports.
public protocol PoseEstimator: Sendable {
    /// Stored with every run, for example "vision-2d" or "mediapipe-heavy".
    var id: String { get }
    /// The points this model can return. Lets metrics check for heel and toe.
    var keypoints: Set<KeypointName> { get }

    /// Estimates the pose of one athlete in one frame.
    /// - Parameters:
    ///   - frame: the full video frame.
    ///   - region: where to look, in full-frame pixels with the origin at the
    ///     top left. Pass the whole frame when the athlete has not been found yet.
    ///   - time: the frame's presentation timestamp.
    /// - Returns: keypoints in full-frame pixels. An empty frame when no
    ///   person is found.
    func estimate(in frame: CVPixelBuffer, region: CGRect, at time: CMTime) async throws -> PoseFrame
}

extension PoseEstimator {
    /// True when the model returns heel and toe points on both feet, which
    /// the ankle and foot metrics need.
    public var supportsFoot: Bool {
        let needed: Set<KeypointName> = [.leftHeel, .rightHeel, .leftBigToe, .rightBigToe]
        return needed.isSubset(of: keypoints)
    }
}
