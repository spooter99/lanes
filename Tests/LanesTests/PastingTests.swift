import AppKit
import Testing
@testable import Lanes

/// Pasting into the writing box, from a clipboard of the test's own: the person's is never read or changed.
@MainActor
@Suite struct PastingTests {
    private let paste = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")

    private func field(_ fill: (NSPasteboard) -> Void) -> MessageField.FieldView {
        let board = NSPasteboard(name: .init("lanes-test-\(UUID().uuidString)"))
        board.clearContents()
        fill(board)
        let field = MessageField.FieldView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
        field.isRichText = false
        field.board = board
        return field
    }

    private var picture: NSBitmapImageRep {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 6, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    }

    /// ⌘⇧⌃4 puts only a picture there. macOS greyed Paste out for it, so ⌘V did nothing.
    @Test func aScreenshotIsPastedAsAFile() throws {
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            let data = try #require(type == .png ? picture.representation(using: .png, properties: [:]) : picture.tiffRepresentation)
            let field = field { $0.setData(data, forType: type) }
            var got: [URL] = []
            field.onFiles = { got += $0 }
            #expect(field.validateUserInterfaceItem(paste))
            field.paste(nil)
            let file = try #require(got.first)
            let saved = try Data(contentsOf: file)
            #expect(got.count == 1 && file.pathExtension == "png" && NSBitmapImageRep(data: saved)?.pixelsWide == 6)
            #expect(field.string.isEmpty)
            try FileManager.default.removeItem(at: file)
        }
    }

    @Test func aCopiedFileIsAttachedToo() {
        let field = field { $0.writeObjects([URL(fileURLWithPath: "/etc/hosts") as NSURL]) }
        var got: [URL] = []
        field.onFiles = { got += $0 }
        #expect(field.validateUserInterfaceItem(paste))
        field.paste(nil)
        #expect(got.map(\.path) == ["/etc/hosts"])
    }

    @Test func wordsStillPasteAsWords() {
        let field = field { $0.setString("hello", forType: .string) }
        var got: [URL] = []
        field.onFiles = { got += $0 }
        #expect(field.validateUserInterfaceItem(paste) && got.isEmpty)
    }

    @Test func nothingToPasteStaysGrey() {
        #expect(!field { _ in }.validateUserInterfaceItem(paste))
        let locked = field { $0.setData(Data([1]), forType: .png) }
        locked.isEditable = false
        #expect(!locked.validateUserInterfaceItem(paste))
    }
}
