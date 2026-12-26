// Draws the Lanes app icon and writes Support/AppIcon.icns.
// Run with: make icon   (or: swift scripts/make-icon.swift <output-dir> [bend|lanes|claude])
//
//   bend     Lanes' icon: four lanes, each a step above the last, round the corner of one bright window. An L.
//   lanes    before that: three coloured lanes running toward one point, one per account.
//   claude   0.11's: Claude's mark on black. The mark is Anthropic's, and the licence doesn't cover it.

import AppKit
import SwiftUI

let outputDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Support"
let design = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "bend"
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Lanes.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

// MARK: The bend

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
/// Apple's grid: an 824-point square in the middle of 1024. This corner is the one macOS 26 and later cuts every icon to.
let body = RoundedRectangle(cornerRadius: 213, style: .continuous).path(in: CGRect(x: 100, y: 100, width: 824, height: 824)).cgPath

func gradient(_ stops: [(UInt32, CGFloat, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: srgb, colors: stops.map { color($0.0, $0.1) } as CFArray, locations: stops.map { $0.2 })!
}

extension CGContext {
    func scoped(_ draw: () -> Void) { saveGState(); draw(); restoreGState() }

    func linear(_ g: CGGradient, _ from: CGPoint, _ to: CGPoint) {
        drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    func fill(_ path: CGPath, _ g: CGGradient, _ from: CGPoint, _ to: CGPoint) {
        scoped { addPath(path); clip(); linear(g, from, to) }
    }

    /// The shadow under a shape. Shadows don't scale with the drawing, so they're scaled here.
    func shadow(under path: CGPath, down: CGFloat, blur: CGFloat, _ alpha: CGFloat) {
        scoped {
            setShadow(offset: CGSize(width: 0, height: -down * ctm.a), blur: blur * ctm.a, color: color(0x120A34, alpha))
            addPath(path); setFillColor(color(0)); fillPath()
        }
    }

    /// Light on an edge: from above left, dimmer along the middle, and a little again below right.
    func light(on path: CGPath, width: CGFloat, _ bright: CGFloat, _ middle: CGFloat, _ low: CGFloat) {
        scoped {
            addPath(path); clip()
            beginTransparencyLayer(auxiliaryInfo: nil)
            addPath(path); setLineWidth(width * 2); setStrokeColor(color(0xFFFFFF)); strokePath()
            setBlendMode(.sourceIn)
            linear(gradient([(0xFFFFFF, bright, 0), (0xFFFFFF, middle, 0.42), (0xFFFFFF, middle, 0.62), (0xFFFFFF, low, 1)]),
                   CGPoint(x: 200, y: 924), CGPoint(x: 924, y: 200))
            endTransparencyLayer()
        }
    }
}

/// Everything above and right of a line that comes down, turns a corner and goes off to the right.
/// The turn eases in and out (a superellipse), and is as deep as a circle's of this radius.
func inside(edge: CGFloat, radius: CGFloat) -> CGPath {
    let path = CGMutablePath(), reach = radius * 1.21, power: CGFloat = 2 / 2.5, center = edge + reach
    path.move(to: CGPoint(x: edge, y: 2000))
    for step in 0...180 {
        let angle = CGFloat(step) / 180 * .pi / 2
        path.addLine(to: CGPoint(x: center - reach * pow(cos(angle), power), y: center - reach * pow(sin(angle), power)))
    }
    path.addLine(to: CGPoint(x: 2000, y: edge))
    path.addLine(to: CGPoint(x: 2000, y: 2000))
    path.closeSubpath()
    return path
}

/// Night to morning, from the outermost lane in: how each looks at its top and at its foot.
let laneColors: [(UInt32, UInt32)] = [(0x4649A4, 0x3A3D9E), (0x7878DE, 0x6F6FDC), (0xDC85B1, 0xDA7DAC), (0xFFB388, 0xFFAE80)]

func drawBend(in ctx: CGContext, size: CGFloat) {
    ctx.scaleBy(x: size / 1024, y: size / 1024)
    let small = size <= 32
    // On whole pixels at the smallest sizes, so the lanes stay sharp.
    let window: CGFloat = size <= 16 ? 640 : 608, step: CGFloat = 128

    ctx.setShadow(offset: CGSize(width: 0, height: -12 * ctx.ctm.a), blur: 26 * ctx.ctm.a, color: color(0x000000, 0.28))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.addPath(body)
    ctx.clip()
    for lane in 0...4 {
        let inward = CGFloat(4 - lane) * step
        // The outermost lane is the whole square: it fills the corner.
        let shape = lane == 0 ? CGPath(rect: CGRect(x: 0, y: 0, width: 1024, height: 1024), transform: nil) : inside(edge: window - inward, radius: 96 + inward)
        if small {
            ctx.shadow(under: shape, down: 0, blur: 22, 0.22)
        } else {
            ctx.shadow(under: shape, down: 14, blur: 62, 0.46)
            ctx.shadow(under: shape, down: 4, blur: 14, 0.28)
        }
        if lane == 4 {
            ctx.fill(shape, gradient([(0xFFFFFE, 1, 0), (0xFFF1E0, 1, 1)]), CGPoint(x: 900, y: 900), CGPoint(x: window, y: window))
        } else {
            let (top, foot) = laneColors[lane]
            ctx.fill(shape, gradient([(top, 1, 0), (foot, 1, 1)]), CGPoint(x: 512, y: 924), CGPoint(x: 512, y: 100))
            if lane == 0 { ctx.linear(gradient([(0x1B1C58, 0, 0), (0x1B1C58, 0.75, 1)]), CGPoint(x: 460, y: 460), CGPoint(x: 150, y: 150)) }
            // The window's light falls on the lanes, most where they turn.
            ctx.scoped {
                ctx.addPath(shape); ctx.clip(); ctx.setBlendMode(.softLight)
                let turn = CGPoint(x: window + 30, y: window + 30)
                ctx.drawRadialGradient(gradient([(0xFFFFFF, 0.7, 0), (0xFFFFFF, 0.25, 0.55), (0xFFFFFF, 0, 1)]),
                                       startCenter: turn, startRadius: 0, endCenter: turn, endRadius: 660, options: [])
            }
        }
        if !small, lane > 0 { ctx.light(on: shape, width: 3.5, lane == 4 ? 1 : 0.55, lane == 4 ? 0.9 : 0.3, lane == 4 ? 1 : 0.55) }
    }
    // Faint: macOS 26 and later light the icon's edge themselves.
    if !small { ctx.light(on: body, width: 5, 0.3, 0.04, 0.15) }
    ctx.endTransparencyLayer()
}

// MARK: Earlier icons

/// The outline of Claude's mark, on the 1024 grid.
let mark: [(CGFloat, CGFloat)] = [
    (490, 208), (506, 214), (514, 225), (531, 403), (534, 408), (537, 405), (597, 309), (636, 256),
    (652, 253), (667, 260), (671, 267), (668, 293), (600, 397), (598, 402), (600, 404), (673, 343),
    (721, 307), (732, 302), (737, 304), (743, 313), (740, 328), (628, 431), (600, 461), (612, 460),
    (773, 422), (805, 437), (807, 448), (804, 454), (795, 466), (775, 478), (699, 484), (638, 486),
    (604, 489), (603, 491), (795, 535), (799, 539), (805, 558), (801, 567), (780, 576), (702, 562),
    (625, 546), (619, 547), (637, 582), (719, 690), (727, 718), (707, 747), (683, 747), (668, 736),
    (628, 692), (562, 608), (556, 602), (552, 601), (551, 606), (570, 707), (582, 780), (569, 799),
    (556, 806), (536, 793), (527, 771), (509, 586), (507, 583), (496, 612), (447, 708), (405, 802),
    (393, 812), (368, 815), (357, 810), (340, 786), (346, 755), (404, 654), (436, 596), (437, 592),
    (432, 591), (289, 698), (264, 701), (260, 698), (246, 682), (250, 659), (262, 644), (433, 527),
    (440, 521), (440, 518), (428, 516), (213, 533), (202, 526), (200, 517), (212, 500), (226, 496),
    (412, 488), (437, 487), (440, 484), (439, 480), (435, 476), (320, 411), (271, 378), (264, 370),
    (263, 353), (276, 341), (306, 346), (460, 446), (466, 447), (464, 443), (337, 280), (334, 262),
    (351, 252), (363, 257), (406, 303), (494, 422), (499, 427), (500, 426), (489, 358), (465, 239),
    (472, 219), (486, 208),
]

/// Claude's mark, in warm white, on black.
func drawClaude(in ctx: CGContext, size: CGFloat) {
    ctx.saveGState()
    ctx.scaleBy(x: size / 1024, y: size / 1024)
    let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(body)
    ctx.setFillColor(color(0x0B0B0B))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip()
    let black = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                           colors: [color(0x242322), color(0x050505)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(black, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    ctx.restoreGState()

    let path = CGMutablePath()
    path.addLines(between: mark.map { CGPoint(x: $0.0, y: $0.1) })
    path.closeSubpath()
    ctx.addPath(path)
    ctx.setFillColor(color(0xFAF9F5))
    ctx.fillPath()

    // A thin edge, so it keeps its shape on a dark Dock.
    ctx.addPath(body)
    ctx.setStrokeColor(color(0xFFFFFF, 0.14))
    ctx.setLineWidth(4)
    ctx.strokePath()
    ctx.restoreGState()
}

/// Draws the lanes into a square context whose side is `size` pixels.
func drawLanes(in ctx: CGContext, size: CGFloat) {
    let s = size / 1024 // everything below is designed on a 1024 grid
    ctx.saveGState()
    ctx.scaleBy(x: s, y: s)

    // Body: Apple's icon grid keeps a margin around an 824 x 824 rounded square.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Soft shadow under the body.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(bodyPath)
    ctx.setFillColor(color(0x141413))
    ctx.fillPath()
    ctx.restoreGState()

    // Background gradient, clipped to the body.
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    let bg = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                        colors: [color(0x2B2140), color(0x0E0C12)] as CFArray,
                        locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // A faint glow where the lanes meet.
    let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                          colors: [color(0xC3A8FF, 0.20), color(0xC3A8FF, 0)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 770), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 770), endRadius: 260, options: [])

    // Three lanes in perspective: wide at the bottom, narrow at the top.
    let bottomY: CGFloat = 196, topY: CGFloat = 742
    let bottomEdges: [CGFloat] = [212, 412, 612, 812]
    let topEdges: [CGFloat] = [452, 492, 532, 572]
    let laneColors: [(UInt32, UInt32)] = [(0xE6DCFF, 0xB8A4F4), (0xA88AFF, 0x7A5BEE), (0x7C52E3, 0x4C2AB3)]
    let gapBottom: CGFloat = 14, gapTop: CGFloat = 3

    for i in 0..<3 {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: bottomEdges[i] + gapBottom, y: bottomY))
        path.addLine(to: CGPoint(x: bottomEdges[i + 1] - gapBottom, y: bottomY))
        path.addLine(to: CGPoint(x: topEdges[i + 1] - gapTop, y: topY))
        path.addLine(to: CGPoint(x: topEdges[i] + gapTop, y: topY))
        path.closeSubpath()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let (light, dark) = laneColors[i]
        let lane = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [color(light), color(dark)] as CFArray,
                              locations: [0, 1])!
        ctx.drawLinearGradient(lane, start: CGPoint(x: 512, y: topY), end: CGPoint(x: 512, y: bottomY), options: [])
        ctx.restoreGState()
    }

    // Dashed centre marks on the middle lane, getting smaller toward the top.
    ctx.setFillColor(color(0xFFFFFF, 0.85))
    let marks: [(y: CGFloat, h: CGFloat, w: CGFloat)] = [(250, 70, 22), (372, 52, 16), (468, 38, 11), (544, 28, 8), (602, 20, 6)]
    for m in marks {
        let r = CGRect(x: 512 - m.w / 2, y: m.y, width: m.w, height: m.h)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: m.w / 2, cornerHeight: m.w / 2, transform: nil))
        ctx.fillPath()
    }
    ctx.restoreGState()

    // Thin highlight on the body's edge.
    ctx.addPath(bodyPath)
    ctx.setStrokeColor(color(0xFFFFFF, 0.10))
    ctx.setLineWidth(4)
    ctx.strokePath()
    ctx.restoreGState()
}

/// Drawn with 16 bits a colour, then brought to 8 with a fine pattern in place of rounding, so the soft shades show no bands.
func dithered(_ ctx: CGContext, _ pixels: Int) -> CGImage {
    let pattern = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
    let from = ctx.data!, row = ctx.bytesPerRow
    var bytes = [UInt8](repeating: 0, count: pixels * pixels * 4)
    for y in 0..<pixels {
        let line = from.advanced(by: y * row).assumingMemoryBound(to: UInt16.self)
        for x in 0..<pixels {
            let nudge = pattern[(y % 4) * 4 + x % 4] * 16 + 8
            for part in 0..<4 { bytes[(y * pixels + x) * 4 + part] = UInt8(min(255, (Int(line[x * 4 + part]) * 256 / 257 + nudge) / 256)) }
        }
    }
    let data = CGDataProvider(data: Data(bytes) as CFData)!
    return CGImage(width: pixels, height: pixels, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels * 4, space: srgb,
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}

func writePNG(pixels: Int, to url: URL) throws {
    let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
    guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 16, bytesPerRow: 0, space: srgb, bitmapInfo: info) else {
        throw NSError(domain: "make-icon", code: 1)
    }
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    switch design {
    case "bend": drawBend(in: ctx, size: CGFloat(pixels))
    case "lanes": drawLanes(in: ctx, size: CGFloat(pixels))
    case "claude": drawClaude(in: ctx, size: CGFloat(pixels))
    default: fatalError("No design called \(design). There's bend, lanes and claude.")
    }
    let rep = NSBitmapImageRep(cgImage: dithered(ctx, pixels))
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

let sizes: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for entry in sizes {
    try writePNG(pixels: entry.pixels, to: iconset.appendingPathComponent("\(entry.name).png"))
}
try writePNG(pixels: 1024, to: URL(fileURLWithPath: outputDir).appendingPathComponent("AppIcon-1024.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", URL(fileURLWithPath: outputDir).appendingPathComponent("AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
print("Wrote \(outputDir)/AppIcon.icns and \(outputDir)/AppIcon-1024.png")
