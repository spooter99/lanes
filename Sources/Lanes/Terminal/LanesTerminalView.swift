import AppKit
import SwiftTerm
import LanesCore

/// The terminal every session, sign-in and account shell runs in.
/// A SwiftTerm `LocalProcessTerminalView` with Lanes' colours, link handling
/// and file drops.
final class LanesTerminalView: LocalProcessTerminalView {
    /// Called for links the person clicks (http(s) and file links).
    var onOpenLink: ((String) -> Void)?
    /// The Glass look: the background is see-through, over the window's blur.
    private(set) var isGlass = false

    init(theme: Preferences.TerminalTheme, fontSize: Double, optionAsMeta: Bool, glass: Bool = false) {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        apply(theme: theme, fontSize: fontSize, optionAsMeta: optionAsMeta)
        setGlass(glass)
        registerForDraggedTypes([.fileURL])
        // SwiftTerm draws with Core Graphics unless asked for Metal. Lanes keeps that
        // default: it's the longest-proven path, and debug snapshots can capture it.
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func apply(theme: Preferences.TerminalTheme, fontSize: Double, optionAsMeta: Bool) {
        font = NSFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
        optionAsMetaKey = optionAsMeta
        applyColors(theme)
    }

    /// A new text size, at once.
    func setFontSize(_ size: Double) {
        guard font.pointSize != CGFloat(size) else { return }
        font = NSFont.monospacedSystemFont(ofSize: CGFloat(size), weight: .regular)
    }

    /// Opens or moves through the terminal's own find bar.
    func find(_ action: NSFindPanelAction) {
        let item = NSMenuItem()
        item.tag = Int(action.rawValue)
        performFindPanelAction(item)
    }

    private(set) var colors: Preferences.TerminalTheme?

    /// Light or dark colours, at once (the theme changed, or the Mac's look).
    func applyColors(_ theme: Preferences.TerminalTheme) {
        guard theme != colors else { return }
        colors = theme
        func set(_ background: UInt32, _ text: UInt32, _ caret: UInt32, _ palette: [SwiftTerm.Color]) {
            nativeBackgroundColor = NSColor(hex: background)
            nativeForegroundColor = NSColor(hex: text)
            caretColor = NSColor(hex: caret)
            installColors(palette)
        }
        switch theme {
        case .night: set(0x17131F, 0xEFEBF7, 0xA98CFF, TerminalPalette.night)
        case .day: set(0xFFFFFF, 0x1B1426, 0x6B46E5, TerminalPalette.day)
        case .dark: set(0x0C0C0B, 0xE8E6E1, 0xD97757, TerminalPalette.dark)
        case .light: set(0xFFFFFF, 0x1F1E1D, 0xC96442, TerminalPalette.light)
        case .matrix:
            nativeBackgroundColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
            nativeForegroundColor = NSColor(srgbRed: 0, green: 1, blue: 0x41 / 255, alpha: 1)
            caretColor = NSColor(srgbRed: 0, green: 1, blue: 0x41 / 255, alpha: 1)
            installColors(TerminalPalette.matrix)
        }
        selectedTextBackgroundColor = NSColor.selectedTextBackgroundColor.withAlphaComponent(0.5)
        // The new background is solid: see-through again in the Glass look.
        if isGlass { backgroundOpacity = Theme.glassTerminal }
        superview?.layer?.backgroundColor = containerBackground
    }

    /// On a card, the background is the card's colour (nil: its own again).
    func setCard(_ color: NSColor?) {
        guard let theme = colors, color != nil || onCard else { return }
        onCard = color != nil
        if let color { nativeBackgroundColor = color } else { colors = nil; applyColors(theme) }
        // Draws every cell again: some colours are worked out from the one behind them.
        // In the Glass look the card itself shows, with no second tint over it.
        backgroundOpacity = !isGlass ? 1 : onCard ? 0 : Theme.glassTerminal
        superview?.layer?.backgroundColor = containerBackground
    }

    private var onCard = false

    /// In the Glass look the terminal's background, and the coloured cells programs draw
    /// (Claude Code's highlights and diffs), are see-through. Applies at once.
    func setGlass(_ glass: Bool) {
        isGlass = glass
        translucentCellBackgrounds = glass
        backgroundOpacity = glass ? Theme.glassTerminal : 1
        superview?.layer?.backgroundColor = containerBackground
    }

    /// What the space around the terminal shows: its colour, or nothing in the Glass look
    /// (or the two see-through tints would add up).
    var containerBackground: CGColor {
        isGlass ? NSColor.clear.cgColor : nativeBackgroundColor.cgColor
    }

    // MARK: Links

    override func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let onOpenLink { onOpenLink(link) } else { super.requestOpenLink(source: source, link: link, params: params) }
    }

    // MARK: Dropping files pastes their paths, as Terminal does

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                               options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return false }
        let text = urls.map { Self.shellQuoted($0.path) }.joined(separator: " ")
        send(txt: text + " ")
        window?.makeFirstResponder(self)
        return true
    }

    static func shellQuoted(_ path: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-+@%,:"))
        if path.unicodeScalars.allSatisfy({ safe.contains($0) }) { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// ANSI 16-colour palettes (SwiftTerm `Color` uses 16-bit channels).
enum TerminalPalette {
    private static func c(_ hex: UInt32) -> SwiftTerm.Color {
        SwiftTerm.Color(red: UInt16((hex >> 16) & 0xFF) * 257, green: UInt16((hex >> 8) & 0xFF) * 257, blue: UInt16(hex & 0xFF) * 257)
    }

    static let night: [SwiftTerm.Color] = [
        0x2A2338, 0xFF7A8A, 0x6FD6A0, 0xFFC95C, 0x7DB4FF, 0xC59BFF, 0x5FD3D8, 0xD9D2E8,
        0x7D7291, 0xFF9DA9, 0x93E6BA, 0xFFDB8C, 0xA5CBFF, 0xDABFFF, 0x8CE6EA, 0xFFFFFF,
    ].map(c)

    static let day: [SwiftTerm.Color] = [
        0x1B1426, 0xC42F45, 0x1F7F52, 0x946000, 0x2A66C4, 0x7A3FD0, 0x0F7A80, 0x6A607C,
        0x978DA9, 0xDB4A5E, 0x2C9A66, 0xB27A08, 0x3F80E0, 0x945CE6, 0x1D959C, 0xB9B0C8,
    ].map(c)

    /// Warm, like the Warm colours: on charcoal (#262624) and on ivory (#FAF9F5).
    static let dark: [SwiftTerm.Color] = [
        0x30302E, 0xE8806A, 0x8DB878, 0xE2B866, 0x7FA9D9, 0xC796C8, 0x6CB8AE, 0xD9D6CC,
        0x6F6D66, 0xF29A85, 0xA6D08E, 0xF0CB7E, 0x9BBEE8, 0xD9AADA, 0x8ACFC5, 0xFAF9F5,
    ].map(c)

    /// Green on black. Other colours stay apart (red and green diffs, warnings), in greener tones.
    static let matrix: [SwiftTerm.Color] = [
        0x000000, 0xFF5A4D, 0x00FF41, 0xD8FF3A, 0x2FA8FF, 0xC77DFF, 0x3AFFD0, 0x9CFFB4,
        0x0A8F2C, 0xFF8577, 0x6BFF8E, 0xE8FF7A, 0x6CC4FF, 0xDBA6FF, 0x7DFFE0, 0xD6FFE0,
    ].map(c)

    static let light: [SwiftTerm.Color] = [
        0x141413, 0xB5432B, 0x3F7D3A, 0x8A5D00, 0x2F6CB3, 0x8B4A98, 0x2A7A75, 0x6F6D66,
        0x9A978D, 0xD0573A, 0x4F9A45, 0xA97A00, 0x3E83D0, 0xA65CB5, 0x349A93, 0xB7B4AA,
    ].map(c)
}
