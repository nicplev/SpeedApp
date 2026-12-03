import Foundation

/// Projected 2D flexion for comparison with a manual trace of the same video.
public enum ProjectedAngles {
    public static func flexion(_ frame: PoseFrame, proximal: KeypointName, joint: KeypointName,
                               distal: KeypointName, minimumConfidence: Double = 0.5,
                               minimumLengthPixels: Double = 20) -> Double? {
        guard frame.multiplePeople != true, let a = frame.keypoints[proximal], let b = frame.keypoints[joint],
              let c = frame.keypoints[distal],
              [a,b,c].allSatisfy({ $0.confidence >= minimumConfidence }) else { return nil }
        let x1 = b.position.x - a.position.x, y1 = b.position.y - a.position.y
        let x2 = c.position.x - b.position.x, y2 = c.position.y - b.position.y
        guard hypot(x1,y1) >= minimumLengthPixels, hypot(x2,y2) >= minimumLengthPixels else { return nil }
        let radians = atan2(abs(x1*y2 - y1*x2), x1*x2 + y1*y2)
        return radians.isFinite ? radians * 180 / .pi : nil
    }

    public static func csv(_ track: PoseTrack) -> String {
        var rows = ["frame,pts_s,estimator,side,knee_flexion_2d_deg,elbow_flexion_2d_deg"]
        for (index, frame) in track.frames.enumerated() {
            for left in [true, false] {
                let knee = flexion(frame, proximal: left ? .leftHip : .rightHip, joint: left ? .leftKnee : .rightKnee,
                                   distal: left ? .leftAnkle : .rightAnkle)
                let elbow = flexion(frame, proximal: left ? .leftShoulder : .rightShoulder, joint: left ? .leftElbow : .rightElbow,
                                    distal: left ? .leftWrist : .rightWrist)
                rows.append([String(index), String(frame.time), TrialCSV.textField(track.estimatorID), left ? "left" : "right",
                             TrialCSV.number(knee), TrialCSV.number(elbow)].joined(separator: ","))
            }
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }
}
