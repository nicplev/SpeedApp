import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import PoseKit
import SprintCore

/// Writes the synthetic scene's model sprint as a real video file: a black
/// frame with one bright disc where the hip is. With `DotPoseEstimator`
/// standing in for a pose model, the whole clip-to-time pipeline can be run
/// on the Mac with a known right answer.
enum SyntheticClip {
    /// A quarter-size version of the reference scene, to keep the test quick.
    static let scene = SyntheticScene(imageWidth: 960, imageHeight: 540, focal: 685.5)

    static let discRadius = 4.0

    /// - Parameters:
    ///   - skipping: frame numbers left out of the file, as a dropped frame would be.
    ///   - hiddenFrames: frames written with no disc, as if the pose model lost the athlete.
    static func write(
        to url: URL,
        frameRate: Int32 = 240,
        duration: Double = 4.4,
        runStart: Double = 1.0,
        skipping: Set<Int> = [],
        hiddenFrames: Set<Int> = []
    ) async throws {
        try? FileManager.default.removeItem(at: url)
        let width = Int(scene.imageWidth)
        let height = Int(scene.imageHeight)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        input.expectsMediaDataInRealTime = false
        // The same time base the app's recorder sets. Without it the writer
        // rounds every timestamp to 1/600 s, which this test caught.
        input.mediaTimeScale = 240_000
        writer.movieTimeScale = 240_000
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? CocoaError(.fileWriteUnknown)
        }
        writer.startSession(atSourceTime: .zero)

        let count = Int((duration * Double(frameRate)).rounded())
        for index in 0..<count where !skipping.contains(index) {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(2))
            }
            guard let pool = adaptor.pixelBufferPool else {
                throw CocoaError(.fileWriteUnknown)
            }
            var created: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created)
            guard let buffer = created else {
                throw CocoaError(.fileWriteUnknown)
            }
            let time = Double(index) / Double(frameRate)
            let hip = scene.project(along: scene.runPosition(at: time, start: runStart), across: scene.laneWidth / 2, up: 0.95)
            let inFrame = hip.x >= 0 && hip.x < scene.imageWidth
            draw(disc: hiddenFrames.contains(index) || !inFrame ? nil : hip, into: buffer)
            let stamp = CMTime(value: CMTimeValue(index), timescale: frameRate)
            guard adaptor.append(buffer, withPresentationTime: stamp) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed {
            throw writer.error ?? CocoaError(.fileWriteUnknown)
        }
    }

    /// Video-range black everywhere, with a soft-edged white disc. The soft
    /// edge lets the disc's centre be found to a fraction of a pixel.
    private static func draw(disc centre: Point2D?, into buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        if let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
            let rows = CVPixelBufferGetHeightOfPlane(buffer, 0)
            let columns = CVPixelBufferGetWidthOfPlane(buffer, 0)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            memset(luma, 16, stride * rows)
            if let centre {
                let pixels = luma.assumingMemoryBound(to: UInt8.self)
                let reach = Int(discRadius.rounded(.up)) + 2
                let cx = Int(centre.x.rounded())
                let cy = Int(centre.y.rounded())
                let yRange = max(0, cy - reach)..<max(0, min(rows, cy + reach + 1))
                let xRange = max(0, cx - reach)..<max(0, min(columns, cx + reach + 1))
                for y in yRange where !xRange.isEmpty {
                    for x in xRange {
                        let dx = Double(x) + 0.5 - centre.x
                        let dy = Double(y) + 0.5 - centre.y
                        let distance = (dx * dx + dy * dy).squareRoot()
                        // Full white inside the disc, fading over one pixel.
                        let cover = min(1, max(0, discRadius + 0.5 - distance))
                        pixels[y * stride + x] = UInt8(16 + cover * 219)
                    }
                }
            }
        }
        if let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) {
            let rows = CVPixelBufferGetHeightOfPlane(buffer, 1)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
            memset(chroma, 128, stride * rows)
        }
    }
}

/// A stand-in pose model: the "hip" is the brightness-weighted centre of
/// whatever is bright inside the region it is told to look at. It only looks
/// inside that region, so it also tests that the pipeline keeps the athlete
/// in the crop.
struct DotPoseEstimator: PoseEstimator {
    let id = "test-dot"
    let keypoints: Set<KeypointName> = [.midHip]

    func estimate(in frame: CVPixelBuffer, region: CGRect, at time: CMTime) async throws -> PoseFrame {
        let seconds = CMTimeGetSeconds(time)
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(frame, 0) else {
            return PoseFrame(time: seconds, keypoints: [:])
        }
        let rows = CVPixelBufferGetHeightOfPlane(frame, 0)
        let columns = CVPixelBufferGetWidthOfPlane(frame, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(frame, 0)
        let pixels = luma.assumingMemoryBound(to: UInt8.self)

        let minX = max(0, Int(region.minX.rounded(.down)))
        let maxX = min(columns, Int(region.maxX.rounded(.up)))
        let minY = max(0, Int(region.minY.rounded(.down)))
        let maxY = min(rows, Int(region.maxY.rounded(.up)))
        guard minX < maxX, minY < maxY else {
            return PoseFrame(time: seconds, keypoints: [:])
        }

        var weight = 0.0
        var sumX = 0.0
        var sumY = 0.0
        for y in minY..<maxY {
            for x in minX..<maxX {
                let value = Double(pixels[y * stride + x]) - 40
                if value > 0 {
                    weight += value
                    sumX += value * (Double(x) + 0.5)
                    sumY += value * (Double(y) + 0.5)
                }
            }
        }
        guard weight > 500 else {
            return PoseFrame(time: seconds, keypoints: [:])
        }
        let position = Point2D(x: sumX / weight, y: sumY / weight)
        return PoseFrame(time: seconds, keypoints: [.midHip: Keypoint(position: position, confidence: 1)])
    }
}
