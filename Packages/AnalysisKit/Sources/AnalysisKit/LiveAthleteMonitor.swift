import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import PoseKit
import SprintCore

/// One live look at the athlete.
public struct LiveSample: Sendable, Hashable {
    /// Seconds on the capture clock.
    public let time: Double
    /// Hip position in frame pixels, or nil if no athlete was found.
    public let hip: Point2D?
    /// Hip position down the lane in metres, or nil if no athlete was found.
    public let along: Double?
    /// Every body point the pose model returned for this look, for reading
    /// the athlete's standing height. Nil if no athlete was found.
    public let pose: PoseFrame?
}

/// Takes an occasional frame from the camera and says where the athlete is.
/// It feeds `RunMonitor`, which decides when to record. It never times
/// anything.
///
/// A frame offered while the last one is still being looked at is skipped, so
/// the camera is never held up.
///
/// Compiled, not yet run on a phone.
public final class LiveAthleteMonitor: @unchecked Sendable {
    private let estimator: any PoseEstimator
    private let calibration: LaneCalibration
    private let lock = NSLock()
    private var busy = false
    private var region: CGRect?
    private var lastHipX: Double?

    /// Hip confidence below this counts as not found.
    public var minimumConfidence = 0.3
    /// How far around the hip the next look reaches, in metres each way.
    /// Wider than in the analysis, because looks are further apart in time.
    public var cropHalfSize = 2.5

    public init(estimator: any PoseEstimator, calibration: LaneCalibration) {
        self.estimator = estimator
        self.calibration = calibration
    }

    /// Call from the capture queue. Returns at once.
    public func offer(
        _ buffer: CVPixelBuffer,
        at time: CMTime,
        handler: @escaping @Sendable (LiveSample) -> Void
    ) {
        let claimed: (region: CGRect?, previousX: Double?)? = lock.withLock {
            if busy {
                return nil
            }
            busy = true
            return (region, lastHipX)
        }
        guard let claimed else {
            return
        }
        let lookIn = claimed.region
        let previousX = claimed.previousX

        let frame = UncheckedBuffer(buffer)
        Task.detached(priority: .userInitiated) { [self] in
            let width = CVPixelBufferGetWidth(frame.buffer)
            let height = CVPixelBufferGetHeight(frame.buffer)
            let whole = CGRect(x: 0, y: 0, width: width, height: height)
            let start = AthleteRegion.startZone(calibration: calibration, imageWidth: width, imageHeight: height)
            let pose = try? await estimator.estimate(in: frame.buffer, region: lookIn ?? start ?? whole, at: time)

            var hip: Point2D?
            var along: Double?
            var next: CGRect?
            var nextX: Double?
            if let found = pose?.hipCentre, found.confidence >= minimumConfidence {
                hip = found.position
                along = calibration.along(atPixelX: found.position.x)
                nextX = found.position.x
                // Lead the crop by how far the hip moved since the last look.
                let lead = previousX.map { found.position.x - $0 } ?? 0
                let scale = calibration.pixelsPerMetre(atPixelX: found.position.x) ?? Double(width) / 24
                next = AthleteRegion.around(
                    centreX: found.position.x + lead,
                    centreY: found.position.y,
                    halfSize: cropHalfSize,
                    pixelsPerMetre: scale,
                    imageWidth: width,
                    imageHeight: height
                )
            }

            let nextRegion = next
            let nextHipX = nextX
            lock.withLock {
                region = nextRegion
                lastHipX = nextHipX
                busy = false
            }
            handler(LiveSample(
                time: CMTimeGetSeconds(time),
                hip: hip,
                along: along,
                pose: hip == nil ? nil : pose
            ))
        }
    }

    /// Forget the athlete, for the next run.
    public func reset() {
        lock.withLock {
            region = nil
            lastHipX = nil
        }
    }
}

/// Carries a pixel buffer into a task. The buffer is only read.
private struct UncheckedBuffer: @unchecked Sendable {
    let buffer: CVPixelBuffer

    init(_ buffer: CVPixelBuffer) {
        self.buffer = buffer
    }
}
