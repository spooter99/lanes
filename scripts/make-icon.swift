// Draws the Lanes app icon and writes Support/AppIcon.icns.
// Run with: make icon   (or: swift scripts/make-icon.swift <output-dir> [claude|lanes])
//
//   claude   Claude's mark on black. The mark is Anthropic's, and the licence doesn't cover it (README).
//   lanes    an original design: three coloured lanes running toward one point, one per account.

import AppKit

let outputDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Support"
let design = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "claude"
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Lanes.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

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

func writePNG(pixels: Int, to url: URL) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw NSError(domain: "make-icon", code: 1)
    }
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    if design == "lanes" { drawLanes(in: ctx, size: CGFloat(pixels)) } else { drawClaude(in: ctx, size: CGFloat(pixels)) }
    let image = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: image)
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
