import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// Writes frames to a movie file with their own timestamps, and keeps the
/// evidence needed to trust the timing afterwards: every timestamp, and how
/// much each frame differs from the one before it.
///
/// Used from the video queue only.
final class ClipRecorder {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private var started = false
    private var previousSignature: [UInt8] = []

    /// Ticks per second for timestamps stored in the file. A multiple of
    /// 240, 120 and 60, so frames at those rates land on whole ticks.
    static let timeScale: CMTimeScale = 240_000

    private(set) var timestamps: [Double] = []
    private(set) var differences: [Double] = []
    /// Frames the writer could not take in time.
    private(set) var writerDroppedFrames = 0

    init(url: URL, width: Int, height: Int, frameRate: Double) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        // About 0.1 bits per pixel per frame: roughly 100 Mbit/s for 4K at
        // 120 fps and 50 Mbit/s for 1080p at 240 fps.
        let bitRate = Int(Double(width * height) * frameRate * 0.1)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded())
            ]
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        // Left alone, the writer stores frame times in 600ths of a second.
        // A 240 fps frame lasts 2.5 of those, so every timestamp read back
        // from the file would be rounded by up to 0.8 ms and the gaps would
        // alternate between 3.3 and 5 ms. Found by the clip test on the Mac.
        // This time base keeps each timestamp to within about 4 microseconds.
        input.mediaTimeScale = Self.timeScale
        writer.movieTimeScale = Self.timeScale
        guard writer.canAdd(input) else {
            throw CaptureError.writerSetupFailed
        }
        writer.add(input)
    }

    func append(_ sampleBuffer: CMSampleBuffer) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if !started {
            guard writer.startWriting() else {
                return
            }
            writer.startSession(atSourceTime: time)
            started = true
        }
        guard writer.status == .writing else {
            return
        }
        guard input.isReadyForMoreMediaData, input.append(sampleBuffer) else {
            writerDroppedFrames += 1
            return
        }
        timestamps.append(CMTimeGetSeconds(time))
        if let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let signature = Self.signature(of: buffer)
            if !previousSignature.isEmpty, previousSignature.count == signature.count {
                differences.append(Self.meanDifference(previousSignature, signature))
            }
            previousSignature = signature
        }
    }

    /// Closes the file. Returns false when nothing usable was written.
    func finish() async -> Bool {
        guard started else {
            writer.cancelWriting()
            return false
        }
        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed
    }

    /// Abandons the file. Used when a recording was armed but no run followed.
    func cancel() {
        if started {
            input.markAsFinished()
        }
        writer.cancelWriting()
    }

    /// A sparse grid of brightness samples, 32 across by 18 down.
    private static func signature(of buffer: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else {
            return []
        }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        guard width > 0, height > 0 else {
            return []
        }
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        let stepX = max(1, width / 32)
        let stepY = max(1, height / 18)
        var out: [UInt8] = []
        out.reserveCapacity(32 * 18)
        var y = stepY / 2
        while y < height {
            var x = stepX / 2
            while x < width {
                out.append(pixels[y * bytesPerRow + x])
                x += stepX
            }
            y += stepY
        }
        return out
    }

    private static func meanDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var total = 0
        for index in a.indices {
            total += abs(Int(a[index]) - Int(b[index]))
        }
        return a.isEmpty ? 0 : Double(total) / Double(a.count)
    }
}
