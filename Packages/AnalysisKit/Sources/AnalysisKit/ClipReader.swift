import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

public enum AnalysisError: Error, Sendable {
    case noVideoTrack
    case cannotRead
    case cancelled
}

/// Reads a recorded clip one frame at a time, each with its own timestamp.
/// Analysis runs after the recording, never during it, so every frame gets
/// looked at however long the pose model takes.
public struct ClipReader: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public struct Info: Sendable {
        public let width: Int
        public let height: Int
        public let duration: Double
        public let nominalFrameRate: Double
    }

    public func info() async throws -> Info {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw AnalysisError.noVideoTrack
        }
        let size = try await track.load(.naturalSize)
        let rate = try await track.load(.nominalFrameRate)
        let duration = try await asset.load(.duration)
        return Info(
            width: Int(size.width.rounded()),
            height: Int(size.height.rounded()),
            duration: CMTimeGetSeconds(duration),
            nominalFrameRate: Double(rate)
        )
    }

    /// One frame of the clip as an image, at the clip's own resolution and
    /// in the same pixel coordinates the pose model sees. Calibration markers
    /// can be tapped on this when a clip is analysed after the event.
    public func image(at seconds: Double = 0) async throws -> CGImage {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        // The exact frame, not the nearest keyframe.
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.appliesPreferredTrackTransform = false
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 240_000)
        return try await generator.image(at: time).image
    }

    /// Calls `body` for every frame in order. The pixel buffer is only valid
    /// inside the call.
    public func forEachFrame(_ body: (CVPixelBuffer, CMTime) async throws -> Void) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw AnalysisError.noVideoTrack
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw AnalysisError.cannotRead
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? AnalysisError.cannotRead
        }
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw AnalysisError.cancelled
            }
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else {
                continue
            }
            try await body(buffer, CMSampleBufferGetPresentationTimeStamp(sample))
        }
        if reader.status == .failed {
            throw reader.error ?? AnalysisError.cannotRead
        }
    }
}
