import CoreGraphics
import SprintCore
import UIKit

/// A drawn picture of the synthetic scene, used where there is no camera
/// (the Simulator). It shows the two lane lines and the eight markers exactly
/// where the scene's camera would see them, so the calibration screen and the
/// whole run flow can be exercised end to end.
///
/// It is a diagram of a made-up scene. Times from the demo run are not
/// measurements of anything.
enum DemoScene {
    static let scene = SyntheticScene.reference1080p

    /// The same scene with the athlete set for two and a half seconds
    /// before going, so the demo shows Ready before the run.
    static let liveScene = SyntheticScene(imageWidth: 1920, imageHeight: 1080, focal: 1371, runStart: 2.5)

    /// How tall the drawn athlete is, in metres.
    static let athleteHeight = 1.78

    static func still() -> CGImage? {
        let width = Int(scene.imageWidth)
        let height = Int(scene.imageHeight)
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        // Core Graphics counts y from the bottom; the scene counts from the top.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        let horizon = scene.project(along: 10, across: 500, up: 0).y
        context.setFillColor(UIColor(red: 0.62, green: 0.76, blue: 0.90, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: horizon))
        context.setFillColor(UIColor(red: 0.62, green: 0.26, blue: 0.20, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: horizon, width: CGFloat(width), height: CGFloat(height) - horizon))

        // Lane lines, drawn well past both ends of the 20 m.
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(2)
        for across in [0, scene.laneWidth] {
            let from = scene.project(along: -4, across: across, up: 0)
            let to = scene.project(along: 24, across: across, up: 0)
            context.move(to: CGPoint(x: from.x, y: from.y))
            context.addLine(to: CGPoint(x: to.x, y: to.y))
            context.strokePath()
        }

        // Flat markers: a small yellow disc on the near line, cyan on the far.
        for mark in scene.marks() {
            let color = mark.line == .near ? UIColor.yellow : UIColor.cyan
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: CGRect(x: mark.pixel.x - 5, y: mark.pixel.y - 2.5, width: 10, height: 5))
            context.setFillColor(UIColor.black.cgColor)
            context.fill(CGRect(x: mark.pixel.x - 0.5, y: mark.pixel.y - 0.5, width: 1, height: 1))
        }
        return context.makeImage()
    }
}
