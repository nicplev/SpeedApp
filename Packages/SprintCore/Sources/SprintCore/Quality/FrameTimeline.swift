import Foundation

/// What the frame timestamps say about a clip: the frame rate actually
/// achieved and whether any frames are missing.
///
/// A file can be labelled 240 fps and still have gaps or repeats. Timing uses
/// the timestamps themselves, and this report makes any gaps visible.
public struct FrameTimeline: Sendable, Hashable, Codable {
    public let frameCount: Int
    /// Frames per second, from the median gap between frames.
    public let frameRate: Double
    /// Typical gap between frames, in seconds.
    public let frameInterval: Double
    /// Frames that should exist but do not, counted from gaps longer than
    /// one and a half intervals.
    public let droppedFrames: Int
    /// Longest gap between two frames, in seconds.
    public let longestGap: Double
    public let duration: Double

    public init(timestamps: [Double]) {
        frameCount = timestamps.count
        guard timestamps.count >= 2 else {
            frameRate = 0
            frameInterval = 0
            droppedFrames = 0
            longestGap = 0
            duration = 0
            return
        }
        var gaps: [Double] = []
        gaps.reserveCapacity(timestamps.count - 1)
        for index in 1..<timestamps.count {
            gaps.append(timestamps[index] - timestamps[index - 1])
        }
        let interval = Statistics.median(gaps) ?? 0
        var dropped = 0
        if interval > 0 {
            for gap in gaps where gap > 1.5 * interval {
                let slots = (gap / interval).rounded()
                guard slots < Double(Int.max - dropped) else { dropped = .max; break }
                dropped += Int(slots) - 1
            }
        }
        frameInterval = interval
        frameRate = interval > 0 ? 1 / interval : 0
        droppedFrames = dropped
        longestGap = gaps.max() ?? 0
        duration = (timestamps.last ?? 0) - (timestamps.first ?? 0)
    }
}

/// Counts frames that are copies of the frame before them.
///
/// The capture layer measures how much each frame differs from the previous
/// one (mean absolute difference of a sparse grid of brightness samples) and
/// passes the list here. A live sensor always produces some noise, so a
/// difference of exactly zero means the frame was repeated, not captured.
public enum RepeatedFrames {
    public static func count(differences: [Double], threshold: Double = 0) -> Int {
        differences.filter { $0 <= threshold }.count
    }
}
