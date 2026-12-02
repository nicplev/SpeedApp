import SwiftUI
import UIKit

/// A dot drawn on the calibration still.
struct ImageMarker: Equatable {
    /// Position in image pixels.
    var pixel: CGPoint
    var color: UIColor
    var label: String
}

/// A line drawn on the calibration still, between two image pixels.
struct ImageLine: Equatable {
    var from: CGPoint
    var to: CGPoint
}

/// A still image the coach can pinch into and tap, with taps reported in
/// image pixels.
///
/// Calibration markers are placed here instead of on the live preview. On the
/// preview one point of screen is about 2.5 cm of track, so a fingertip cannot
/// do better than several centimetres. Zoomed in, one image pixel is three
/// points wide and a tap lands within a pixel or two.
struct ZoomableImage: UIViewRepresentable {
    let image: CGImage
    let markers: [ImageMarker]
    /// Drawn under the markers: the fitted split lines, once there is a fit.
    var lines: [ImageLine] = []
    /// Bumped by the parent to return to the whole picture.
    var resetToken: Int = 0
    let onTap: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap)
    }

    func makeUIView(context: Context) -> ZoomContainer {
        let view = ZoomContainer()
        view.configure(coordinator: context.coordinator)
        view.setImage(image)
        view.setMarkers(markers)
        view.setLines(lines)
        context.coordinator.lastReset = resetToken
        return view
    }

    func updateUIView(_ view: ZoomContainer, context: Context) {
        context.coordinator.onTap = onTap
        view.setImage(image)
        view.setMarkers(markers)
        view.setLines(lines)
        if context.coordinator.lastReset != resetToken {
            context.coordinator.lastReset = resetToken
            view.zoomOut(animated: true)
        }
    }

    final class Coordinator {
        var onTap: (CGPoint) -> Void
        var lastReset = 0

        init(onTap: @escaping (CGPoint) -> Void) {
            self.onTap = onTap
        }
    }
}

final class ZoomContainer: UIView, UIScrollViewDelegate {
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private var markerViews: [UIView] = []
    private var markers: [ImageMarker] = []
    private var lines: [ImageLine] = []
    private let lineLayer = CAShapeLayer()
    private var currentImage: CGImage?
    private var laidOutSize: CGSize = .zero
    private weak var coordinator: ZoomableImage.Coordinator?

    /// Points on screen per image pixel at full zoom.
    private let pointsPerPixelAtFullZoom: CGFloat = 3

    func configure(coordinator: ZoomableImage.Coordinator) {
        self.coordinator = coordinator
        backgroundColor = .black

        scrollView.delegate = self
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.decelerationRate = .fast
        addSubview(scrollView)

        imageView.contentMode = .scaleToFill
        imageView.isUserInteractionEnabled = true
        // Show real pixels when zoomed in, not a smoothed blur.
        imageView.layer.magnificationFilter = .nearest
        scrollView.addSubview(imageView)

        lineLayer.fillColor = UIColor.clear.cgColor
        lineLayer.strokeColor = UIColor.systemGreen.cgColor
        imageView.layer.addSublayer(lineLayer)

        // A single tap only. A double-tap-to-zoom gesture would hold every
        // tap back for a third of a second while it waited to see whether a
        // second one followed, and taps made in quick succession were lost.
        // Zooming is by pinch.
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        imageView.addGestureRecognizer(tap)
        imageView.accessibilityLabel = "Calibration picture"
        imageView.accessibilityHint = "Pinch to zoom in, then tap the base of the marker."
        imageView.isAccessibilityElement = true
    }

    func setImage(_ image: CGImage) {
        guard currentImage !== image else {
            return
        }
        currentImage = image
        imageView.image = UIImage(cgImage: image)
        laidOutSize = .zero
        setNeedsLayout()
    }

    func setMarkers(_ newMarkers: [ImageMarker]) {
        guard newMarkers != markers else {
            return
        }
        markers = newMarkers
        rebuildMarkers()
    }

    func setLines(_ newLines: [ImageLine]) {
        guard newLines != lines else {
            return
        }
        lines = newLines
        positionMarkers()
    }

    func zoomOut(animated: Bool) {
        scrollView.setZoomScale(scrollView.minimumZoomScale, animated: animated)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        guard let image = currentImage, bounds.width > 0, bounds.height > 0 else {
            return
        }
        // Only start over when the space changes, so a zoomed view is not
        // reset by an unrelated layout pass.
        guard laidOutSize != bounds.size else {
            return
        }
        laidOutSize = bounds.size

        let pixelSize = CGSize(width: image.width, height: image.height)
        let fit = min(bounds.width / pixelSize.width, bounds.height / pixelSize.height)
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 1
        scrollView.zoomScale = 1
        let fitted = CGSize(width: pixelSize.width * fit, height: pixelSize.height * fit)
        imageView.frame = CGRect(origin: .zero, size: fitted)
        scrollView.contentSize = fitted
        scrollView.maximumZoomScale = max(1, pointsPerPixelAtFullZoom / fit)
        centreContent()
        positionMarkers()
    }

    // MARK: - Gestures

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard let image = currentImage, imageView.bounds.width > 0 else {
            return
        }
        let point = recognizer.location(in: imageView)
        let scale = CGFloat(image.width) / imageView.bounds.width
        let pixel = CGPoint(x: point.x * scale, y: point.y * scale)
        guard pixel.x >= 0, pixel.y >= 0, pixel.x <= CGFloat(image.width), pixel.y <= CGFloat(image.height) else {
            return
        }
        coordinator?.onTap(pixel)
    }

    // MARK: - UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centreContent()
        positionMarkers()
    }

    private func centreContent() {
        let horizontal = max(0, (scrollView.bounds.width - scrollView.contentSize.width) / 2)
        let vertical = max(0, (scrollView.bounds.height - scrollView.contentSize.height) / 2)
        scrollView.contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }

    // MARK: - Markers

    private func rebuildMarkers() {
        for view in markerViews {
            view.removeFromSuperview()
        }
        markerViews = markers.map { marker in
            let view = MarkerView(color: marker.color, label: marker.label)
            imageView.addSubview(view)
            return view
        }
        positionMarkers()
    }

    /// Markers sit on their pixel and stay the same size on screen at every
    /// zoom, so they never hide the thing they mark.
    private func positionMarkers() {
        guard let image = currentImage, imageView.bounds.width > 0 else {
            return
        }
        let scale = imageView.bounds.width / CGFloat(image.width)
        let zoom = max(scrollView.zoomScale, 0.01)
        for (view, marker) in zip(markerViews, markers) {
            view.center = CGPoint(x: marker.pixel.x * scale, y: marker.pixel.y * scale)
            view.transform = CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom)
        }

        // Lines stay hair-thin on screen at every zoom, and reach a little
        // past each lane line so they can be seen at a glance.
        let path = UIBezierPath()
        for line in lines {
            let from = CGPoint(x: line.from.x * scale, y: line.from.y * scale)
            let to = CGPoint(x: line.to.x * scale, y: line.to.y * scale)
            let reach = 10 / zoom
            let length = max(hypot(to.x - from.x, to.y - from.y), 0.001)
            let unit = CGPoint(x: (to.x - from.x) / length, y: (to.y - from.y) / length)
            path.move(to: CGPoint(x: from.x - unit.x * reach, y: from.y - unit.y * reach))
            path.addLine(to: CGPoint(x: to.x + unit.x * reach, y: to.y + unit.y * reach))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lineLayer.frame = imageView.bounds
        lineLayer.path = path.cgPath
        lineLayer.lineWidth = 1.5 / zoom
        CATransaction.commit()
    }
}

/// A ring with a centre dot and a short label. The ring leaves the marked
/// pixel itself visible.
private final class MarkerView: UIView {
    init(color: UIColor, label: String) {
        super.init(frame: CGRect(x: 0, y: 0, width: 28, height: 28))
        isUserInteractionEnabled = false
        backgroundColor = .clear

        let ring = CAShapeLayer()
        ring.path = UIBezierPath(ovalIn: bounds.insetBy(dx: 4, dy: 4)).cgPath
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = color.cgColor
        ring.lineWidth = 2
        ring.shadowColor = UIColor.black.cgColor
        ring.shadowOpacity = 0.9
        ring.shadowRadius = 1
        ring.shadowOffset = .zero
        layer.addSublayer(ring)

        let dot = CAShapeLayer()
        dot.path = UIBezierPath(ovalIn: CGRect(x: 13, y: 13, width: 2, height: 2)).cgPath
        dot.fillColor = color.cgColor
        layer.addSublayer(dot)

        let text = UILabel()
        text.text = label
        text.font = .systemFont(ofSize: 11, weight: .semibold)
        text.textColor = color
        text.shadowColor = .black
        text.shadowOffset = CGSize(width: 0, height: 1)
        text.sizeToFit()
        text.center = CGPoint(x: bounds.midX, y: -6)
        addSubview(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }
}
