import SwiftUI
import AppKit
import LanesCore

/// Markdown as it's written, set as it reads: headings large, marks quiet, code in its own type. One view
/// to read and to change, with nothing to switch.
struct MarkdownField: NSViewRepresentable {
    @Binding var text: String
    var label = "Text"
    var takesCursor = false
    var onLink: (String) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let page = Page(usingTextLayoutManager: false)
        page.isRichText = false
        page.allowsUndo = true
        page.drawsBackground = false
        page.usesFindBar = true
        page.isAutomaticQuoteSubstitutionEnabled = false
        page.isAutomaticDashSubstitutionEnabled = false
        page.isAutomaticTextReplacementEnabled = false
        page.textContainerInset = NSSize(width: 9, height: 14)
        page.textContainer?.lineFragmentPadding = 5
        page.textContainer?.widthTracksTextView = true
        page.isVerticallyResizable = true
        page.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        page.autoresizingMask = [.width]
        page.delegate = context.coordinator
        page.setAccessibilityLabel(label)
        let scroll = NSScrollView()
        scroll.documentView = page
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        context.coordinator.page = page
        if takesCursor { DispatchQueue.main.async { page.window?.makeFirstResponder(page) } }
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.write = { text = $0 }
        (view.documentView as? Page)?.onLink = onLink
        guard let page = coordinator.page else { return }
        let ink = Inks(context.environment), changed = coordinator.inks != ink
        coordinator.inks = ink
        page.insertionPointColor = ink.ink
        if page.string != text {
            // Someone else changed it: the cursor stays by the same words.
            let old = page.string as NSString, new = text as NSString, at = min(page.selectedRange().location, old.length)
            let before = old.substring(to: at), after = old.substring(from: at)
            page.string = text
            page.setSelectedRange(NSRange(location: text.hasPrefix(before) ? at : text.hasSuffix(after) ? new.length - (after as NSString).length : min(at, new.length), length: 0))
            coordinator.style()
        } else if changed { coordinator.style() }
    }

    struct Inks: Equatable {
        let ink: NSColor, quiet: NSColor, faint: NSColor, well: NSColor
        @MainActor init(_ environment: EnvironmentValues) {
            ink = NSColor(Theme.ink.resolve(in: environment))
            quiet = NSColor(Theme.inkSecondary.resolve(in: environment))
            faint = NSColor(Theme.inkTertiary.resolve(in: environment)).withAlphaComponent(0.75)
            well = NSColor(Theme.selected.resolve(in: environment))
        }
    }

    /// Opens what a link in the text names, with ⌘-click or a plain click on a note's name.
    final class Page: NSTextView {
        var onLink: (String) -> Void = { _ in }

        override func clicked(onLink link: Any, at index: Int) { if let link = link as? String { onLink(link) } }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var page: Page?
        var inks: Inks?
        var write: (String) -> Void = { _ in }

        func textDidChange(_ notification: Notification) {
            guard let page else { return }
            style()
            write(page.string)
        }

        func style() {
            guard let page, let inks, let storage = page.textStorage, page.markedRange().length == 0 else { return }
            MarkdownLook.apply(to: storage, inks)
            page.typingAttributes = MarkdownLook.plain(inks)
            page.linkTextAttributes = [.foregroundColor: inks.ink, .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: inks.faint, .cursor: NSCursor.pointingHand]
        }
    }
}

/// How Markdown looks while it's written.
@MainActor
enum MarkdownLook {
    private static let size: CGFloat = 13.5

    static func plain(_ inks: MarkdownField.Inks) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = 3
        style.baseWritingDirection = .natural
        return [.font: NSFont.systemFont(ofSize: size), .foregroundColor: inks.ink, .paragraphStyle: style]
    }

    private static func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text, options: [.anchorsMatchLines]) }
    private static let heading = pattern(#"^(#{1,6})[ \t]+(.*)$"#), item = pattern(#"^([ \t]*)([-*+]|\d+[.)])([ \t]+)(\[[ xX]\][ \t]+)?"#), quote = pattern(#"^>.*$"#)
    private static let bold = pattern(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#), code = pattern(#"(`+)([^`\n]+)\1"#), link = pattern(#"(\[)([^\]\n]+)(\]\()([^)\n]+)(\))"#), fence = pattern(#"^```[^\n]*\n(?:.*\n)*?```[ \t]*$"#)

    static func apply(to storage: NSTextStorage, _ inks: MarkdownField.Inks) {
        let text = storage.string, all = NSRange(location: 0, length: (text as NSString).length)
        func each(_ pattern: NSRegularExpression, _ work: (NSTextCheckingResult) -> Void) { pattern.enumerateMatches(in: text, range: all) { found, _, _ in if let found { work(found) } } }
        storage.beginEditing()
        storage.setAttributes(plain(inks), range: all)
        each(heading) { found in
            let level = found.range(at: 1).length, style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            style.paragraphSpacing = 5
            style.paragraphSpacingBefore = found.range.location == 0 ? 0 : level == 1 ? 8 : 4
            storage.addAttributes([.font: NSFont.systemFont(ofSize: level == 1 ? 17 : level == 2 ? 15 : size, weight: .semibold), .paragraphStyle: style], range: found.range)
            storage.addAttribute(.foregroundColor, value: inks.faint, range: found.range(at: 1))
        }
        each(item) { found in
            let mark = found.range(at: 2), style = NSMutableParagraphStyle(), indent = CGFloat(found.range(at: 1).length) * 4
            style.lineSpacing = 4
            style.paragraphSpacing = 3
            style.headIndent = indent + ((text as NSString).substring(with: NSRange(location: mark.location, length: mark.length + found.range(at: 3).length)) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width
            storage.addAttribute(.paragraphStyle, value: style, range: (text as NSString).paragraphRange(for: found.range))
            storage.addAttribute(.foregroundColor, value: inks.faint, range: mark)
            if found.range(at: 4).location != NSNotFound { storage.addAttribute(.foregroundColor, value: inks.quiet, range: found.range(at: 4)) }
        }
        each(quote) { storage.addAttribute(.foregroundColor, value: inks.quiet, range: $0.range) }
        each(bold) { found in
            let marks = found.range(at: 1).length, inside = found.range(at: 2)
            storage.enumerateAttribute(.font, in: inside) { font, range, _ in
                if let font = font as? NSFont { storage.addAttribute(.font, value: NSFont.systemFont(ofSize: font.pointSize, weight: .semibold), range: range) }
            }
            for place in [found.range.location, NSMaxRange(found.range) - marks] { storage.addAttribute(.foregroundColor, value: inks.faint, range: NSRange(location: place, length: marks)) }
        }
        each(link) { found in
            // Of a note's line, its name is what counts.
            storage.addAttribute(.link, value: (text as NSString).substring(with: found.range(at: 4)), range: found.range(at: 2))
            for part in [1, 3, 4, 5] { storage.addAttributes([.foregroundColor: inks.faint, .font: NSFont.systemFont(ofSize: size - 1.5)], range: found.range(at: part)) }
        }
        each(code) { storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: size - 1.5, weight: .regular), .backgroundColor: inks.well], range: $0.range(at: 2)); storage.addAttribute(.foregroundColor, value: inks.faint, range: $0.range(at: 1)) }
        each(fence) { storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: size - 1.5, weight: .regular), .foregroundColor: inks.quiet], range: $0.range) }
        storage.endEditing()
    }
}
