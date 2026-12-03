// Draws the Baseline app icon candidates. Each mark is written as 1024 px
// default, dark and tinted PNGs, SVG masters and a preview sheet.
//
//   bend   Lane lines sweeping round a track bend into the straight: the shape
//          of a sprint speed curve.
//   b      Five horizontal lane lines, short and longer in turn, that stack
//          into an abstract B.
//
//   swift Tools/appicon/make_icon.swift docs/app-icon

import AppKit
import ImageIO
import UniformTypeIdentifiers

// All geometry is on a 100 unit grid with y down.

/// One shape of a mark: an outline to fill, or a centre line to stroke.
struct Shape {
    let path: CGPath
    let svgPath: String
    /// Line width when stroked; nil fills the path.
    let strokeWidth: Double?
}

struct Mark {
    let name: String
    let shapes: [Shape]
}

/// The bend: lines come up from the bottom edge, round a quarter circle and
/// run off the right edge along the straight.
func bendMark() -> Mark {
    // The outer line meets the bottom edge at x = 18, clear of the corner mask.
    let centreX = 86.0
    let radii = [35.0, 46.0, 57.0, 68.0]
    let width = 3.6
    let shapes = radii.map { radius -> Shape in
        let x = centreX - radius
        let y = 100 - radius
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x, y: 104))
        path.addArc(
            tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: centreX, y: y), radius: radius)
        path.addLine(to: CGPoint(x: 104, y: y))
        let svg = "M\(x) 104V100A\(radius) \(radius) 0 0 1 \(centreX) \(y)H104"
        return Shape(path: path, svgPath: svg, strokeWidth: width)
    }
    return Mark(name: "bend", shapes: shapes)
}

/// The B: lines share a left edge and end in a half circle on the right.
func bMark() -> Mark {
    let left = 24.0
    let thickness = 9.5
    let pitch = 14.0
    let lengths = [34.0, 50.0, 34.0, 55.0, 34.0]
    let top = (100.0 - (pitch * Double(lengths.count - 1) + thickness)) / 2
    let radius = thickness / 2
    let shapes = lengths.enumerated().map { index, length -> Shape in
        let y = top + pitch * Double(index)
        let run = length - radius
        let path = CGMutablePath()
        path.move(to: CGPoint(x: left, y: y))
        path.addLine(to: CGPoint(x: left + run, y: y))
        path.addArc(
            tangent1End: CGPoint(x: left + length, y: y),
            tangent2End: CGPoint(x: left + length, y: y + radius), radius: radius)
        path.addArc(
            tangent1End: CGPoint(x: left + length, y: y + thickness),
            tangent2End: CGPoint(x: left + run, y: y + thickness), radius: radius)
        path.addLine(to: CGPoint(x: left, y: y + thickness))
        path.closeSubpath()
        let svg = "M\(left) \(y)h\(run)a\(radius) \(radius) 0 0 1 0 \(thickness)h-\(run)z"
        return Shape(path: path, svgPath: svg, strokeWidth: nil)
    }
    return Mark(name: "b", shapes: shapes)
}

struct Variant {
    let name: String
    let backgroundTop: String
    let backgroundBottom: String
    let line: String
}

let variants = [
    Variant(name: "default", backgroundTop: "#D24E30", backgroundBottom: "#BE3F27", line: "#FFFFFF"),
    Variant(name: "dark", backgroundTop: "#1C1412", backgroundBottom: "#0F0B0A", line: "#E2583B"),
    Variant(name: "tinted", backgroundTop: "#000000", backgroundBottom: "#000000", line: "#FFFFFF"),
]

func color(_ hex: String) -> CGColor {
    let value = UInt32(hex.dropFirst(), radix: 16)!
    return CGColor(
        srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
        green: CGFloat((value >> 8) & 0xFF) / 255,
        blue: CGFloat(value & 0xFF) / 255,
        alpha: 1)
}

/// Draws one mark and variant into a square of `side` pixels at `origin`.
func draw(
    _ mark: Mark, _ variant: Variant, in context: CGContext, origin: CGPoint, side: CGFloat,
    masked: Bool
) {
    context.saveGState()
    context.translateBy(x: origin.x, y: origin.y + side)
    context.scaleBy(x: side / 100, y: -side / 100)
    let square = CGRect(x: 0, y: 0, width: 100, height: 100)
    if masked {
        context.addPath(CGPath(
            roundedRect: square, cornerWidth: 22.5, cornerHeight: 22.5, transform: nil))
        context.clip()
    }
    context.clip(to: square)
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(variant.backgroundTop), color(variant.backgroundBottom)] as CFArray,
        locations: [0, 1])!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 100),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    for shape in mark.shapes {
        context.addPath(shape.path)
        if let width = shape.strokeWidth {
            context.setStrokeColor(color(variant.line))
            context.setLineWidth(width)
            context.strokePath()
        } else {
            context.setFillColor(color(variant.line))
            context.fillPath()
        }
    }
    context.restoreGState()
}

func makeContext(width: Int, height: Int) -> CGContext {
    CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
}

func write(_ context: CGContext, to url: URL) {
    let destination = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
}

func svg(_ mark: Mark, _ variant: Variant) -> String {
    let paths = mark.shapes.map { shape -> String in
        if let width = shape.strokeWidth {
            return "<path d=\"\(shape.svgPath)\" fill=\"none\" stroke=\"\(variant.line)\" "
                + "stroke-width=\"\(width)\"/>"
        }
        return "<path d=\"\(shape.svgPath)\" fill=\"\(variant.line)\"/>"
    }.joined(separator: "\n")
    return """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="1024" height="1024">
        <defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" stop-color="\(variant.backgroundTop)"/>
        <stop offset="1" stop-color="\(variant.backgroundBottom)"/>
        </linearGradient></defs>
        <rect width="100" height="100" fill="url(#bg)"/>
        \(paths)
        </svg>

        """
}

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

for mark in [bendMark(), bMark()] {
    for variant in variants {
        let context = makeContext(width: 1024, height: 1024)
        draw(mark, variant, in: context, origin: .zero, side: 1024, masked: false)
        let stem = "baseline-\(mark.name)-\(variant.name)"
        write(context, to: output.appendingPathComponent("\(stem).png"))
        try svg(mark, variant).write(
            to: output.appendingPathComponent("\(stem).svg"), atomically: true, encoding: .utf8)
    }

    // Preview sheet: each variant with the home screen mask, large and at 60 pt (@2x).
    let big: CGFloat = 320, small: CGFloat = 120, gap: CGFloat = 48
    let sheetWidth = Int(gap + CGFloat(variants.count) * (big + gap))
    let sheetHeight = Int(gap + big + gap + small + gap)
    let sheet = makeContext(width: sheetWidth, height: sheetHeight)
    sheet.setFillColor(color("#E9E6E0"))
    sheet.fill(CGRect(x: 0, y: 0, width: sheetWidth, height: sheetHeight))
    for (index, variant) in variants.enumerated() {
        let x = gap + CGFloat(index) * (big + gap)
        draw(
            mark, variant, in: sheet, origin: CGPoint(x: x, y: gap + small + gap), side: big,
            masked: true)
        draw(
            mark, variant, in: sheet, origin: CGPoint(x: x + (big - small) / 2, y: gap),
            side: small, masked: true)
    }
    write(sheet, to: output.appendingPathComponent("preview-\(mark.name).png"))
}
print("Wrote icons and previews to \(output.path)")
