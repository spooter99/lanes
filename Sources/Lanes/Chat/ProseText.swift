import SwiftUI
import AppKit
import LanesCore

/// How conversation text is set: its size and the colours of the look that's on.
struct ProseStyle: Hashable {
    var size: CGFloat = Theme.bodySize
    var lineSpacing: CGFloat = 4.5
    /// A quotation: quieter.
    var quiet = false
    var dark: Bool
    var purple = false
    var matrix = false
    /// The session's folder, so files named in the text open.
    var folder: String?
    /// Whether it will be drawn again as it is.
    var kept = true

    func color(_ color: Theme.Adaptive) -> NSColor {
        var environment = EnvironmentValues()
        environment.colorScheme = dark ? .dark : .light
        environment.lanesPurple = purple
        environment.lanesMatrix = matrix
        return NSColor(color.resolve(in: environment))
    }

    /// Reading text: a touch softer than headings and what's in bold.
    var words: NSColor { quiet ? color(Theme.inkSecondary) : color(Theme.ink).withAlphaComponent(dark ? 0.86 : 0.92) }
    var strong: NSColor { quiet ? color(Theme.inkSecondary) : color(Theme.ink) }
    var line: CGFloat { (size * 1.2 + lineSpacing).rounded() }
}

extension EnvironmentValues {
    /// How big the chat's words are.
    @Entry var chatTextSize: CGFloat = Theme.bodySize
    /// The session's folder, for text that names files in it.
    @Entry var proseFolder: String?
    /// The reply the text is part of, for its menu.
    @Entry var reply: Reply?
}

/// One of Claude's replies, whole.
struct Reply: Equatable {
    let id: String
    let text: String
}

/// Paragraphs, headings and lists set as one piece of text, so a selection runs across all of
/// them, each paragraph reads from its own side, and wrapped list items stay lined up.
struct ProseText: NSViewRepresentable, Equatable {
    let blocks: [ChatMarkdown.Block]
    let style: ProseStyle
    nonisolated static func == (a: ProseText, b: ProseText) -> Bool { a.style == b.style && a.blocks == b.blocks }
    @Environment(\.openURL) private var openURL
    /// The chat it's in, if any: what's typed here goes to its writing box.
    @Environment(ChatStore.self) private var chat: ChatStore?
    @Environment(\.reply) private var reply

    /// Room at the sides for the box behind code that starts a line.
    static let side: CGFloat = 4

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ProseView {
        let view = ProseView.make()
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: ProseView, context: Context) {
        context.coordinator.open = { openURL($0) }
        view.chat = chat
        view.reply = reply
        view.open = { openURL($0) }
        view.show(Prose.text(blocks, style: style), chip: style.color(Theme.bubble))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ProseView, context: Context) -> CGSize? {
        let width = proposal.width ?? 600
        guard width.isFinite, width > 40 else { return CGSize(width: max(0, min(width, 600)), height: style.line) }
        return CGSize(width: width, height: nsView.height(for: width))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var open: (URL) -> Void = { _ in }
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)) else { return false }
            MainActor.assumeIsolated { open(url) }
            return true
        }
    }
}

/// A Mac text view that only shows: no scrolling of its own, no insertion point, and its selection
/// goes when something else is clicked.
final class ProseView: NSTextView {
    weak var chat: ChatStore?
    var reply: Reply?
    var open: (URL) -> Void = { _ in }
    private var heights: [CGFloat: CGFloat] = [:]
    private var shown: NSAttributedString?
    /// Trying a width: changing the text's width makes the view set its own size again, which would undo it.
    private var measuring = false

    /// Room left at the sides.
    private var side: CGFloat = 0

    static func make(side: CGFloat = ProseText.side) -> ProseView {
        let storage = NSTextStorage(), manager = ProseLayout(), container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        let view = ProseView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.side = side
        view.textContainerInset = NSSize(width: side, height: 0)
        // Links and files already look their part; only the pointer changes.
        view.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        return view
    }

    func show(_ text: NSAttributedString, chip: NSColor) {
        (layoutManager as? ProseLayout)?.chip = chip
        guard shown !== text else { return }
        shown = text
        heights = [:]
        textStorage?.setAttributedString(text)
    }

    func height(for width: CGFloat) -> CGFloat {
        if let known = heights[width] { return known }
        guard let layoutManager, let textContainer else { return 0 }
        measuring = true
        defer { measuring = false }
        fit(width)
        layoutManager.ensureLayout(for: textContainer)
        let height = ceil(layoutManager.usedRect(for: textContainer).height)
        heights[width] = height
        return height
    }

    private func fit(_ width: CGFloat) {
        let inner = max(1, width - 2 * side)
        if textContainer?.size.width != inner { textContainer?.size = NSSize(width: inner, height: CGFloat.greatestFiniteMagnitude) }
    }

    override func setFrameSize(_ size: NSSize) {
        if !measuring, size.width > 40 { fit(size.width) }
        super.setFrameSize(size)
    }

    /// Drawn at the width it has, whichever was tried last.
    override func viewWillDraw() {
        if bounds.width > 40 { fit(bounds.width) }
        super.viewWillDraw()
    }

    override var canBecomeKeyView: Bool { false }

    // MARK: Its menu

    /// What's under the pointer first (a link, a file), then the whole reply, then macOS's own.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        for item in menu.items where Self.isForEditing(item) { menu.removeItem(item) }
        var mine: [NSMenuItem] = []
        func add(_ title: String, _ act: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = Act(act)
            mine.append(item)
        }
        if let link = link(at: event) {
            let isFile = link.scheme == nil || link.isFileURL
            add(isFile ? "Open Beside the Chat" : "Open Link") { [weak self] in self?.open(link) }
            if link.isFileURL {
                if let chat { add("Add to Your Message") { if !chat.files.contains(link) { chat.files.append(link) }; chat.focusRequests += 1 } }
                add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([link]) }
            }
            add(isFile ? "Copy Path" : "Copy Link") { Self.copy(isFile ? link.path : link.absoluteString) }
            mine.append(.separator())
        }
        if let reply {
            add("Copy Reply as Markdown") { Self.copy(reply.text) }
            if let chat { add("Read Beside the Chat") { chat.panel = .reading(id: reply.id, reply.text) } }
            mine.append(.separator())
        }
        for (index, item) in mine.enumerated() { menu.insertItem(item, at: index) }
        // One line where what was between two of them is gone.
        for item in menu.items where item.isSeparatorItem {
            let index = menu.index(of: item)
            if index == 0 || index == menu.numberOfItems - 1 || menu.items[index - 1].isSeparatorItem { menu.removeItem(item) }
        }
        return menu
    }

    /// Items for changing text, which has no place in a conversation; and macOS's own for links, which
    /// would open a file in its app, past the panel.
    private static func isForEditing(_ item: NSMenuItem) -> Bool {
        let action = item.action.map(NSStringFromSelector) ?? "", name = item.identifier?.rawValue ?? ""
        return ["_openLinkFromMenu:", "copyLink:", "cut:", "paste:", "pasteAsPlainText:", "toggleQuickLookPreviewPanel:", "showWritingTools:"].contains(action)
            || ["OpenWith", "SpellingAndGrammar", "Substitutions", "WritingTools"].contains { name.hasSuffix($0) }
            || item.submenu?.items.contains { $0.action == #selector(NSText.underline(_:)) } == true
    }

    private final class Act: NSObject { let run: () -> Void; init(_ run: @escaping () -> Void) { self.run = run } }
    @objc private func run(_ item: NSMenuItem) { (item.representedObject as? Act)?.run() }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func link(at event: NSEvent) -> URL? {
        let point = convert(event.locationInWindow, from: nil)
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let inside = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: inside, in: textContainer)
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(inside) else { return nil }
        let link = storage.attribute(.link, at: layoutManager.characterIndexForGlyph(at: glyph), effectiveRange: nil)
        return link as? URL ?? (link as? String).flatMap(URL.init(string:))
    }

    /// Typing after selecting something here goes on in the writing box.
    override func keyDown(with event: NSEvent) {
        let scalar = event.characters?.unicodeScalars.first?.value ?? 0
        // Letters and the like, not Return, Escape, the arrows or a shortcut.
        let writes = scalar >= 0x20 && scalar != 0x7F && !(0xF700...0xF8FF).contains(scalar) && event.modifierFlags.isDisjoint(with: [.command, .control])
        guard writes, let field = chat?.field, field.window === window, window?.makeFirstResponder(field) == true else { super.keyDown(with: event); return }
        field.keyDown(with: event)
    }

    override func paste(_ sender: Any?) {
        guard let field = chat?.field, field.window === window, window?.makeFirstResponder(field) == true else { return }
        field.paste(sender)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(run(_:)) { return true }
        return item.action == #selector(paste(_:)) ? chat?.field?.window === window : super.validateUserInterfaceItem(item)
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { setSelectedRange(NSRange(location: 0, length: 0)) }
        return resigned
    }

    /// Copies plain text, with the line breaks and tick boxes people expect.
    override func copy(_ sender: Any?) {
        let range = selectedRange()
        guard range.length > 0, let storage = textStorage else { return }
        var out = ""
        storage.enumerateAttributes(in: range) { attributes, part, _ in
            guard attributes[ProseLayout.margin] == nil else { return }
            out += (attributes[.attachment] as? ProseBox).map { $0.done ? "[x]" : "[ ]" } ?? (storage.string as NSString).substring(with: part)
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(out.replacingOccurrences(of: "\u{2028}", with: "\n"), forType: .string)
    }
}

/// Draws a soft box behind code in a line of text.
final class ProseLayout: NSLayoutManager {
    static let code = NSAttributedString.Key("lanes.code")
    static let margin = NSAttributedString.Key("lanes.margin")
    /// A whole row's own colour, from edge to edge.
    static let row = NSAttributedString.Key("lanes.row")
    final class Row: NSObject {
        let fill: NSColor, edge: NSColor?
        init(fill: NSColor, edge: NSColor?) { (self.fill, self.edge) = (fill, edge) }
    }
    var chip: NSColor = .clear

    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        if let textStorage, let container = textContainers.first {
            textStorage.enumerateAttribute(Self.row, in: characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)) { value, range, _ in
                guard let row = value as? Row else { return }
                enumerateLineFragments(forGlyphRange: glyphRange(forCharacterRange: range, actualCharacterRange: nil)) { line, _, _, _, _ in
                    let place = NSRect(x: origin.x, y: origin.y + line.minY, width: container.size.width, height: line.height)
                    row.fill.setFill()
                    place.fill(using: .sourceOver)
                    row.edge?.setFill()
                    if row.edge != nil { NSRect(x: place.minX, y: place.minY, width: 3, height: place.height).fill() }
                }
            }
        }
        super.drawBackground(forGlyphRange: glyphs, at: origin)
        guard let textStorage, let container = textContainers.first else { return }
        chip.setFill()
        textStorage.enumerateAttribute(Self.code, in: characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)) { value, range, _ in
            guard let height = value as? CGFloat else { return }
            enumerateEnclosingRects(forGlyphRange: glyphRange(forCharacterRange: range, actualCharacterRange: nil),
                                    withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                let box = NSRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
                NSBezierPath(roundedRect: box.offsetBy(dx: origin.x, dy: origin.y), xRadius: 4, yRadius: 4).fill()
            }
        }
    }
}

/// A task's box: ticked or not.
final class ProseBox: NSTextAttachment {
    var done = false
}

/// Sets Markdown blocks as text. Kept, since the same reply draws again and again.
@MainActor
enum Prose {
    private static let cache: NSCache<Key, NSAttributedString> = { let c = NSCache<Key, NSAttributedString>(); c.countLimit = 600; return c }()

    private final class Key: NSObject {
        let blocks: [ChatMarkdown.Block], style: ProseStyle
        init(_ blocks: [ChatMarkdown.Block], _ style: ProseStyle) { self.blocks = blocks; self.style = style }
        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(style)
            hasher.combine(blocks.count)
            if case .paragraph(let text)? = blocks.first { hasher.combine(text) }
            if case .heading(_, let text)? = blocks.first { hasher.combine(text) }
            if case .list(let items)? = blocks.first { hasher.combine(items.first?.text) }
            return hasher.finalize()
        }
        override func isEqual(_ object: Any?) -> Bool { (object as? Key).map { $0.style == style && $0.blocks == blocks } ?? false }
    }

    static func text(_ blocks: [ChatMarkdown.Block], style: ProseStyle) -> NSAttributedString {
        guard style.kept else { return set(blocks, style) }
        let key = Key(blocks, style)
        if let kept = cache.object(forKey: key) { return kept }
        let made = set(blocks, style)
        cache.setObject(made, forKey: key)
        return made
    }

    /// Arabic and Hebrew letters are smaller than Latin ones at the same size, and need more room between lines.
    private static func metrics(_ rtl: Bool, _ size: CGFloat, _ style: ProseStyle) -> (size: CGFloat, line: CGFloat) {
        let base = (size * 1.2 + style.lineSpacing).rounded()
        return rtl ? (size + 1, base + 4) : (size, base)
    }

    private static func set(_ blocks: [ChatMarkdown.Block], _ style: ProseStyle) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            let next = index + 1 < blocks.count ? blocks[index + 1] : nil
            let after = space(after: block, before: next, style)
            switch block {
            case .heading(let level, let text):
                let rtl = TextDirection.isRightToLeft(text)
                let size = style.size + (level == 1 ? 2 : level == 2 ? 1 : 0)
                let m = metrics(rtl, size, style)
                add(text, to: out, style, size: m.size, weight: .semibold, color: style.strong, paragraph: paragraph(rtl, line: m.line, after: after))
            case .paragraph(let text):
                let rtl = TextDirection.isRightToLeft(text)
                let m = metrics(rtl, style.size, style)
                add(text, to: out, style, size: m.size, weight: .regular, color: style.words, paragraph: paragraph(rtl, line: m.line, after: after))
            case .list(let items):
                list(items, to: out, style, after: after)
            default: break
            }
        }
        // Without the last paragraph's own line break, which would add an empty line.
        if out.length > 0, out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        return NSAttributedString(attributedString: out)
    }

    static func space(after block: ChatMarkdown.Block, before next: ChatMarkdown.Block?, _ style: ProseStyle) -> CGFloat {
        guard let next else { return 0 }
        let unit = style.size
        if case .heading = next { return (unit * 1.4).rounded() }
        if case .heading = block { return (unit * 0.45).rounded() }
        // "Worth knowing:" stays close to its list.
        if case .list = next, case .paragraph = block { return (unit * 0.45).rounded() }
        return (unit * 0.72).rounded()
    }

    private static func list(_ items: [ChatMarkdown.ListItem], to out: NSMutableAttributedString, _ style: ProseStyle, after: CGFloat) {
        let rtl = TextDirection.isRightToLeft(items.map(\.text))
        let m = metrics(rtl, style.size, style)
        // Numbers of two or three digits need a wider margin.
        let digits = items.compactMap(\.number).map(\.count).max() ?? 0
        let first = digits > 0 ? max(20, CGFloat(digits) * m.size * 0.62 + 6) : 18
        for (index, item) in items.enumerated() {
            let last = index == items.count - 1
            let start = CGFloat(item.depth) * 20
            let hang = start + (item.done != nil ? 23 : item.number == nil ? 18 : first)
            let pieces = item.text.components(separatedBy: "\n\n")
            for (n, piece) in pieces.enumerated() {
                let end = last && n == pieces.count - 1 ? after : n < pieces.count - 1 ? 4 : (style.size * 0.32).rounded()
                let p = paragraph(rtl, line: m.line, after: end)
                p.headIndent = hang
                p.firstLineHeadIndent = n == 0 ? start : hang
                p.tabStops = [NSTextTab(textAlignment: .natural, location: hang)]
                p.defaultTabInterval = 20
                let from = out.length
                if n == 0 { marker(item, to: out, style, size: m.size) }
                add(piece, to: out, style, size: m.size, weight: .regular, color: style.words, paragraph: p)
                out.addAttribute(.paragraphStyle, value: p, range: NSRange(location: from, length: out.length - from))
                out.addAttribute(.baselineOffset, value: lift(m.line, m.size), range: NSRange(location: from, length: out.length - from))
            }
        }
    }

    private static func marker(_ item: ChatMarkdown.ListItem, to out: NSMutableAttributedString, _ style: ProseStyle, size: CGFloat) {
        let quiet = style.color(Theme.inkTertiary)
        if let done = item.done {
            let box = ProseBox()
            box.done = done
            let colors = done ? [style.color(Theme.canvas), style.color(Theme.inkSecondary)] : [quiet]
            box.image = NSImage(systemSymbolName: done ? "checkmark.square.fill" : "square", accessibilityDescription: done ? "Done" : "To do")?
                .withSymbolConfiguration(.init(pointSize: size - 1, weight: .regular).applying(.init(paletteColors: colors)))
            if let picture = box.image { box.bounds = NSRect(x: 0, y: -2, width: picture.size.width, height: picture.size.height) }
            out.append(NSAttributedString(attachment: box))
            out.append(NSAttributedString(string: "\t"))
        } else {
            let mark = item.number ?? (item.depth % 2 == 0 ? "•" : "◦")
            out.append(NSAttributedString(string: mark + "\t", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular),
                .foregroundColor: style.color(Theme.inkSecondary),
            ]))
        }
    }

    private static func paragraph(_ rtl: Bool, line: CGFloat, after: CGFloat) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        p.alignment = rtl ? .right : .left
        p.minimumLineHeight = line
        p.maximumLineHeight = line
        p.paragraphSpacing = after
        return p
    }

    /// Text sits at the bottom of a tall line: this puts it in the middle.
    private static func lift(_ line: CGFloat, _ size: CGFloat) -> CGFloat { ((line - size * 1.2) / 2).rounded(.down) }

    private static func add(_ markdown: String, to out: NSMutableAttributedString, _ style: ProseStyle, size: CGFloat, weight: NSFont.Weight,
                            color: NSColor, paragraph: NSParagraphStyle) {
        let start = out.length
        let shown = Redaction.text(markdown.replacingOccurrences(of: "\n", with: "\u{2028}"))
        let parsed = (try? AttributedString(markdown: shown, options: .init(allowsExtendedAttributes: false, interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                                           failurePolicy: .returnPartiallyParsedIfPossible))) ?? AttributedString(shown)
        let lift = lift(paragraph.minimumLineHeight, size)
        for run in parsed.runs {
            let words = String(parsed[run.range].characters)
            let intent = run.inlinePresentationIntent ?? []
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color]
            if intent.contains(.code) {
                attributes[.font] = NSFont.monospacedSystemFont(ofSize: size - 1.5, weight: weight == .regular ? .regular : .medium)
                attributes[ProseLayout.code] = (size * 1.36).rounded()
                if let file = file(words, in: style.folder) {
                    attributes[.link] = file
                    attributes[.toolTip] = "Open \(file.lastPathComponent) beside the chat"
                } else if let link = run.link ?? URL(string: words).flatMap({ ["http", "https"].contains($0.scheme) ? $0 : nil }) {
                    attributes[.link] = link
                    attributes[.toolTip] = link.absoluteString
                }
                // Code reads left to right inside Arabic too, brackets included.
                attributes[.writingDirection] = [NSWritingDirection.leftToRight.rawValue | NSWritingDirectionFormatType.embedding.rawValue]
                // The box's own margins: a thin space that never breaks from the code, left out when copying.
                var margin = attributes
                margin[.font] = NSFont.systemFont(ofSize: size - 3)
                margin[.kern] = 1.5
                margin[ProseLayout.margin] = true
                out.append(NSAttributedString(string: "\u{202F}", attributes: margin))
                out.append(NSAttributedString(string: words, attributes: attributes))
                out.append(NSAttributedString(string: "\u{202F}", attributes: margin))
                continue
            }
            let strong = intent.contains(.stronglyEmphasized)
            var font = NSFont.systemFont(ofSize: size, weight: strong ? .semibold : weight)
            if intent.contains(.emphasized) { font = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(.italic), size: size) ?? font }
            attributes[.font] = font
            if strong { attributes[.foregroundColor] = style.strong }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link {
                attributes.merge(linked(link, style)) { $1 }
                out.append(NSAttributedString(string: words, attributes: attributes))
            } else {
                let piece = NSMutableAttributedString(string: words, attributes: attributes)
                for (range, url) in addresses(in: words) { piece.addAttributes(linked(url, style), range: range) }
                out.append(piece)
            }
        }
        out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]))
        out.addAttributes([.paragraphStyle: paragraph, .baselineOffset: lift], range: NSRange(location: start, length: out.length - start))
    }

    private static func linked(_ url: URL, _ style: ProseStyle) -> [NSAttributedString.Key: Any] {
        [.link: url, .foregroundColor: style.strong, .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: style.color(Theme.inkTertiary),
         .toolTip: url.scheme == nil || url.isFileURL ? url.path : url.absoluteString]
    }

    private static let address = try! NSRegularExpression(pattern: #"https?://[^\s<>"'`]*[^\s<>"'`.,;:!?)\]}»”’]"#)

    /// Web addresses written out in the text.
    private static func addresses(in text: String) -> [(NSRange, URL)] {
        guard text.contains("://") else { return [] }
        return address.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)).compactMap { match in
            URL(string: (text as NSString).substring(with: match.range)).map { (match.range, $0) }
        }
    }

    private static let filePattern = try! NSRegularExpression(pattern: #"^(?:~|\.{1,2})?[\w@+./-]*\w\.\w{1,10}(?::\d+(?:[-:]\d+)?)?$"#)

    /// A file named in the text, if it's really there: it opens beside the chat.
    static func file(_ text: String, in folder: String?) -> URL? {
        guard let folder, text.count < 300, filePattern.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil else { return nil }
        var path = text.replacingOccurrences(of: #":\d+([-:]\d+)?$"#, with: "", options: .regularExpression)
        if path.hasPrefix("~/") { path = NSHomeDirectory() + path.dropFirst() }
        if !path.hasPrefix("/") { path = folder + "/" + path }
        return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
    }
}
