import AppKit
import SwiftUI
import Testing
@testable import Lanes
@testable import LanesCore

@Suite("Makers' marks")
@MainActor
struct MakerMarkTests {
    /// Every mark is there, in the middle, and fills its square about as much as the others.
    @Test(arguments: Maker.allCases) func eachMarkFillsItsSquare(_ maker: Maker) {
        let box = MakerShape(maker: maker).path(in: CGRect(x: 0, y: 0, width: 100, height: 100)).boundingRect
        #expect(abs(box.midX - 50) < 2 && abs(box.midY - 50) < 2, "\(box)")
        #expect(box.width > 90 && box.width < 112 && box.height > 90 && box.height < 112, "\(box)")
        let image = MakerMark.image(maker, size: 16)
        #expect(image.isTemplate && image.size == NSSize(width: 16, height: 16))
    }

    /// Small text in a maker's colour reads at 4.5 to 1 or better on every surface it can sit on.
    @Test(arguments: Maker.allCases) func eachColourReadsAsSmallText(_ maker: Maker) {
        for look in ["light", "dark", "purple light", "purple dark", "matrix"] {
            var environment = EnvironmentValues()
            environment.colorScheme = look.hasSuffix("light") ? .light : .dark
            environment.lanesPurple = look.hasPrefix("purple")
            environment.lanesMatrix = look == "matrix"
            for surface in [Theme.canvas, Theme.chrome, Theme.surface, Theme.bubble] {
                let contrast = Self.contrast(maker.tint.resolve(in: environment), surface.resolve(in: environment), environment)
                #expect(contrast >= 4.5, "\(maker) in \(look): \(contrast)")
            }
        }
    }

    /// The menu bar's icon follows the menu bar's colour, and has its gaps: neither blank nor a plain square.
    @Test func theMenuBarIconShowsItsLanes() throws {
        #expect(MenuBarIcon.image.isTemplate)
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 18, pixelsHigh: 18, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        MenuBarIcon.image.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
        NSGraphicsContext.restoreGraphicsState()
        // Along the row under the top edge: lane, gap, lane, gap, lane, gap, window. Sharp even with one pixel a point.
        let row = (5...12).map { bitmap.colorAt(x: $0, y: 3)?.alphaComponent ?? -1 }
        #expect(row.map { $0 > 0.95 } == [true, true, false, true, true, false, true, true] && row.allSatisfy { $0 > 0.95 || $0 < 0.05 }, "\(row)")
    }

    private static func contrast(_ a: Color, _ b: Color, _ environment: EnvironmentValues) -> Double {
        func light(_ color: Color) -> Double {
            let c = color.resolve(in: environment)
            return 0.2126 * Double(c.linearRed) + 0.7152 * Double(c.linearGreen) + 0.0722 * Double(c.linearBlue)
        }
        let (x, y) = (light(a), light(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
