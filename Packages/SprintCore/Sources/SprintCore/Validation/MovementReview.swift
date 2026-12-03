import Foundation

public enum LimbSide: String, CaseIterable, Codable, Sendable { case left, right }
public enum LimbJoint: String, CaseIterable, Codable, Sendable { case knee, elbow }

public struct AngleReading: Sendable {
    public let degrees: Double
    public let landmarks: [Point2D]
}

extension ProjectedAngles {
    public static func reading(_ frame: PoseFrame, joint: LimbJoint, side: LimbSide) -> AngleReading? {
        let names: (KeypointName, KeypointName, KeypointName)
        switch (joint, side) {
        case (.knee, .left): names = (.leftHip, .leftKnee, .leftAnkle)
        case (.knee, .right): names = (.rightHip, .rightKnee, .rightAnkle)
        case (.elbow, .left): names = (.leftShoulder, .leftElbow, .leftWrist)
        case (.elbow, .right): names = (.rightShoulder, .rightElbow, .rightWrist)
        }
        guard let value = flexion(frame, proximal: names.0, joint: names.1, distal: names.2) else { return nil }
        return AngleReading(degrees: value, landmarks: [names.0,names.1,names.2].compactMap { frame.keypoints[$0]?.position })
    }
}

/// A crossing is on the original video clock. Only navigate to frames whose PTS still matches.
public enum MovementReview {
    public static func stationFrame(_ metres: Double, track: PoseTrack, timing: TimingResult?) -> Int? {
        guard let event = timing?.crossings?.first(where: { $0.distance == metres && $0.status == .measured }),
              let i = event.afterFrame, let pts = event.afterTime, track.frames.indices.contains(i),
              abs(track.frames[i].time - pts) < 0.00001 else { return nil }
        return i
    }
}
