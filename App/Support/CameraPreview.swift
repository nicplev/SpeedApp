import AVFoundation
import SwiftUI
import UIKit

/// The live camera picture, with conversions between points on screen and
/// pixels in the recorded frame. Calibration taps go through here.
final class PreviewView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // The layer class is set above, so this cast cannot fail.
        layer as! AVCaptureVideoPreviewLayer
    }

    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?

    func attach(session: AVCaptureSession, device: AVCaptureDevice?) {
        previewLayer.session = session
        // Show the whole frame, never a cropped one: the coach has to see
        // every marker.
        previewLayer.videoGravity = .resizeAspect
        guard let device else {
            return
        }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotationCoordinator = coordinator
        rotationObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelPreview,
            options: [.initial, .new]
        ) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            DispatchQueue.main.async {
                guard let connection = self?.previewLayer.connection,
                      connection.isVideoRotationAngleSupported(angle) else {
                    return
                }
                connection.videoRotationAngle = angle
            }
        }
    }

    /// A point on screen to a pixel in the recorded frame.
    func pixel(atViewPoint point: CGPoint, videoSize: CGSize) -> CGPoint {
        let normalised = previewLayer.captureDevicePointConverted(fromLayerPoint: point)
        return CGPoint(x: normalised.x * videoSize.width, y: normalised.y * videoSize.height)
    }

    /// A pixel in the recorded frame to a point on screen.
    func viewPoint(forPixel pixel: CGPoint, videoSize: CGSize) -> CGPoint {
        guard videoSize.width > 0, videoSize.height > 0 else {
            return .zero
        }
        let normalised = CGPoint(x: pixel.x / videoSize.width, y: pixel.y / videoSize.height)
        return previewLayer.layerPointConverted(fromCaptureDevicePoint: normalised)
    }
}

/// Lets SwiftUI views reach the preview for point conversion.
final class PreviewHandle {
    weak var view: PreviewView?
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?
    let handle: PreviewHandle

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.attach(session: session, device: device)
        handle.view = view
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        handle.view = uiView
    }
}
