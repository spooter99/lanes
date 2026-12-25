import SwiftUI
import AppKit
import LanesCore

/// The colours code is written in, over any of Lanes' surfaces. Quiet ones, so the code reads as
/// text first. They follow the Mac's light or dark by themselves.
@MainActor
enum CodeInk {
    /// The colour for one sort of word (light, dark).
    static func color(_ kind: CodeTokens.Kind) -> NSColor { colors[kind] ?? .labelColor }

    private static let colors: [CodeTokens.Kind: NSColor] = Dictionary(uniqueKeysWithValues: CodeTokens.Kind.allCases.map { kind in
        let (light, dark): (UInt32, UInt32) = switch kind {
        case .comment: (0x8F8C84, 0x7D7B74)
        case .text: (0x3E7A3C, 0xA5C48A)
        case .number: (0x9A5B00, 0xE0B580)
        case .keyword: (0x7A4BB8, 0xBFA6E6)
        case .type: (0x1C6E85, 0x8AC0D0)
        case .call: (0x2B62AE, 0x8DB4EA)
        case .key: (0x80591B, 0xD4BC93)
        case .tag: (0xB0483A, 0xE39B8E)
        }
        return (kind, NSColor(name: nil) { NSColor(hex: $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light) })
    })

    private final class Box { let value: AttributedString; init(_ value: AttributedString) { self.value = value } }
    private static let lines: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 4_000; return c }()

    /// One line of code, coloured. Kept, since the same lines draw again and again.
    static func line(_ code: String, language: String) -> AttributedString {
        let key = "\(language)|\(code)" as NSString
        if let kept = lines.object(forKey: key) { return kept.value }
        var out = AttributedString(code)
        for token in CodeTokens.tokens(in: code, language: language) {
            guard let range = Range(token.range, in: code), let place = Range(range, in: out) else { continue }
            out[place].foregroundColor = Color(nsColor: color(token.kind))
        }
        lines.setObject(Box(out), forKey: key)
        return out
    }
}

/// A whole file of code: line numbers that stay put, colours, and the Mac's own text underneath,
/// so any length scrolls smoothly, and selecting and Find work as they do elsewhere.
struct CodeFile: NSViewRepresentable {
    let text: String
    let language: String
    /// Every letter in the one colour (the Matrix theme).
    @Environment(\.lanesMatrix) private var matrix

    func makeNSView(context: Context) -> CodeFileView { CodeFileView() }

    func updateNSView(_ view: CodeFileView, context: Context) {
        view.show(text, language: language, plain: matrix)
        view.setInk(NSColor(Theme.ink.resolve(in: context.environment)), numbers: NSColor(Theme.inkTertiary.resolve(in: context.environment)))
    }
}

final class CodeFileView: NSView {
    private let scroll = NSScrollView()
    private let page: NSTextView
    private let gutter = Gutter()
    private var shown: (text: String, language: String, plain: Bool)?
    private var colouring: Task<Void, Never>?
    private static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    /// Longer files stay plain: colouring them would take longer than it's worth.
    private static let longest = 600_000

    override init(frame: NSRect) {
        page = NSTextView(usingTextLayoutManager: false)
        super.init(frame: frame)
        page.isEditable = false
        page.isSelectable = true
        page.isRichText = false
        page.drawsBackground = false
        page.usesFindBar = true
        page.isIncrementalSearchingEnabled = true
        page.textContainerInset = NSSize(width: 0, height: 6)
        page.textContainer?.lineFragmentPadding = 12
        page.minSize = .zero
        page.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        page.isVerticallyResizable = true
        page.layoutManager?.allowsNonContiguousLayout = true
        page.setAccessibilityLabel("Code")
        scroll.documentView = page
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.contentView.postsBoundsChangedNotifications = true
        gutter.page = page
        addSubview(gutter)
        addSubview(scroll)
        for (name, view) in [(NSView.boundsDidChangeNotification, scroll.contentView), (NSView.frameDidChangeNotification, page)] as [(Notification.Name, NSView)] {
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: name, object: view)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    @objc private func moved() { gutter.needsDisplay = true }

    func setInk(_ ink: NSColor, numbers: NSColor) {
        gutter.color = numbers
        guard baseInk != ink else { return }
        baseInk = ink
        colour()
    }

    private var baseInk: NSColor?

    func show(_ text: String, language: String, plain: Bool) {
        guard shown?.text != text || shown?.language != language || shown?.plain != plain else { return }
        let sameFile = shown != nil
        shown = (text, language, plain)
        // Prose and pages squeezed onto one line wrap; code keeps its lines.
        var longest = 0, current = 0, count = 1
        for unit in text.utf16 { if unit == 10 { longest = max(longest, current); current = 0; count += 1 } else { current += 1 } }
        let wraps = max(longest, current) > 400 || ["", "txt", "md", "markdown", "log"].contains(language.lowercased())
        page.isHorizontallyResizable = !wraps
        page.autoresizingMask = wraps ? [.width] : []
        page.textContainer?.widthTracksTextView = wraps
        page.textContainer?.size = NSSize(width: wraps ? scroll.contentSize.width : .greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        if wraps { page.frame.size.width = scroll.contentSize.width }
        gutter.lines = count
        // Claude rewrote it: the place you were at stays.
        let place = scroll.contentView.bounds.origin
        page.string = text
        colour()
        needsLayout = true
        if sameFile { scroll.contentView.scroll(to: place); scroll.reflectScrolledClipView(scroll.contentView) }
    }

    /// Plain at once, coloured a moment later: finding the words happens off to the side.
    private func colour() {
        guard let shown, let storage = page.textStorage else { return }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3.5
        let all = NSRange(location: 0, length: storage.length)
        storage.setAttributes([.font: Self.font, .foregroundColor: baseInk ?? .labelColor, .paragraphStyle: style], range: all)
        colouring?.cancel()
        guard !shown.plain, storage.length < Self.longest else { return }
        colouring = Task { [weak self] in
            let tokens = await Task.detached { CodeTokens.tokens(in: shown.text, language: shown.language) }.value
            guard let self, !Task.isCancelled, let storage = self.page.textStorage, self.shown?.text == shown.text else { return }
            storage.beginEditing()
            for token in tokens where NSMaxRange(token.range) <= storage.length { storage.addAttribute(.foregroundColor, value: CodeInk.color(token.kind), range: token.range) }
            storage.endEditing()
        }
    }

    override func layout() {
        super.layout()
        let digits = max(2, String(gutter.lines).count)
        let width = CGFloat(digits) * 7.3 + 18
        gutter.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        scroll.frame = NSRect(x: width, y: 0, width: max(0, bounds.width - width), height: bounds.height)
        gutter.needsDisplay = true
    }

    /// The line numbers, drawn beside the lines in view.
    private final class Gutter: NSView {
        weak var page: NSTextView?
        var lines = 1
        var color: NSColor = .tertiaryLabelColor { didSet { if color != oldValue { needsDisplay = true } } }
        /// Where a line was last counted from, so scrolling a long file doesn't count from its top.
        private var known = (character: 0, line: 1, length: -1)

        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let page, let layout = page.layoutManager, let container = page.textContainer else { return }
            let text = page.string as NSString
            let visible = page.visibleRect.offsetBy(dx: 0, dy: -page.textContainerOrigin.y)
            let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
            let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            var index = text.lineRange(for: NSRange(location: min(characters.location, text.length), length: 0)).location
            var number = line(at: index, in: text)
            let top = convert(NSPoint(x: 0, y: page.textContainerOrigin.y), from: page).y
            let style: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: color]
            func write(_ number: Int, in rect: NSRect) {
                let label = "\(number)" as NSString, size = label.size(withAttributes: style)
                label.draw(at: NSPoint(x: bounds.width - size.width - 4, y: top + rect.minY + (15 - size.height) / 2), withAttributes: style)
            }
            while index < text.length, index <= NSMaxRange(characters) {
                let glyph = layout.glyphIndexForCharacter(at: index)
                write(number, in: layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil))
                index = NSMaxRange(text.lineRange(for: NSRange(location: index, length: 0)))
                number += 1
            }
            if index >= text.length, layout.extraLineFragmentTextContainer != nil { write(number, in: layout.extraLineFragmentRect) }
        }

        private func line(at index: Int, in text: NSString) -> Int {
            if known.length != text.length || known.character > index { known = (0, 1, text.length) }
            var number = known.line, at = known.character
            while at < index {
                at = NSMaxRange(text.lineRange(for: NSRange(location: at, length: 0)))
                number += 1
            }
            known = (index, number, text.length)
            return number
        }
    }
}
