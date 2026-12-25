import SwiftUI
import AppKit
import LanesCore

/// The word at the cursor that asks for a list: "/" at the start of a message, "@" anywhere.
struct FieldToken: Equatable {
    enum Kind: Equatable { case command, file }
    let kind: Kind
    /// What follows the mark.
    let query: String
    /// The whole word, mark included.
    let range: NSRange
}

/// Keys the lists and the message history want before the text does. The answer says whether they took it.
enum FieldKey { case up, down, enter, tab, escape }

/// A Mac text box for messages: it grows as you type, each paragraph reads from the side its
/// language does, and files or pictures dropped or pasted in become attachments.
struct MessageField: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var placeholder: String
    var maxLines = 10
    var focusOnAppear = true
    var focusRequests = 0
    var onMake: (NSTextView) -> Void = { _ in }
    var onKey: (FieldKey) -> Bool = { _ in false }
    var onToken: (FieldToken?) -> Void = { _ in }
    var onSend: () -> Void
    var onEscape: () -> Void = {}
    var onBacktab: (() -> Void)?
    /// Files dropped or pasted in.
    var onFiles: ([URL]) -> Void
    /// Files are held over the text.
    var onDropping: (Bool) -> Void = { _ in }
    @Environment(\.self) private var environment

    /// Every line is this tall whatever the script, so the box doesn't jump between Arabic and English.
    static func lineHeight(_ size: CGFloat) -> CGFloat { (size * 20 / 14).rounded() }
    static let inset: CGFloat = 4
    static let oneLine: CGFloat = lineHeight(Theme.bodySize) + inset * 2
    private var size: CGFloat { environment.chatTextSize }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        // Built from its parts so it measures with one layout engine from the start.
        let storage = NSTextStorage(), manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        let view = FieldView(frame: .zero, textContainer: container)
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.font = .systemFont(ofSize: size)
        view.textContainerInset = NSSize(width: 0, height: Self.inset)
        view.isVerticallyResizable = true
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.isContinuousSpellCheckingEnabled = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.registerForDraggedTypes([.fileURL, .png, .tiff])
        view.setAccessibilityLabel("Message")
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .none
        scroll.documentView = view
        view.string = text
        view.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
        onMake(view)
        context.coordinator.update(view)
        view.onWidth = { [weak coordinator = context.coordinator, weak view] in if let view { coordinator?.measure(view) } }
        view.takesCursor = focusOnAppear
        DispatchQueue.main.async {
            // A long draft comes back at its end, where the cursor is, once the box has its height.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { view.scrollRangeToVisible(view.selectedRange()) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? FieldView else { return }
        if view.string != text, !view.hasMarkedText() {
            view.string = text
            // What could be undone belonged to the text that was here.
            context.coordinator.undo.removeAllActions()
            view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
        }
        context.coordinator.update(view)
        if context.coordinator.focused != focusRequests {
            context.coordinator.focused = focusRequests
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MessageField
        var focused: Int
        let undo = UndoManager()
        private var token: FieldToken?

        init(_ parent: MessageField) { self.parent = parent; focused = parent.focusRequests }

        func update(_ view: FieldView) {
            let ink = NSColor(Theme.ink.resolve(in: parent.environment))
            if view.textColor != ink { view.textColor = ink }
            if view.font?.pointSize != parent.size { view.font = .systemFont(ofSize: parent.size) }
            view.placeholderColor = NSColor(Theme.inkTertiary.resolve(in: parent.environment))
            view.insertionPointColor = NSColor(Theme.accent.resolve(in: parent.environment))
            if view.placeholder != parent.placeholder { view.placeholder = parent.placeholder; view.needsDisplay = true }
            view.onFiles = { [weak self] in self?.parent.onFiles($0) }
            view.onDropping = { [weak self] in self?.parent.onDropping($0) }
            view.onSend = { [weak self] in self?.parent.onSend() }
            view.setParagraphs()
            measure(view)
        }

        func measure(_ view: NSTextView) {
            guard let manager = view.layoutManager, let container = view.textContainer, view.frame.width > 1 else { return }
            manager.ensureLayout(for: container)
            let line = MessageField.lineHeight(parent.size)
            let lines = max(line, manager.usedRect(for: container).height)
            let needed = min(line * CGFloat(parent.maxLines), lines.rounded(.up)) + MessageField.inset * 2
            if abs(parent.height - needed) > 0.5 { DispatchQueue.main.async { self.parent.height = needed } }
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? FieldView else { return }
            parent.text = view.string
            view.setParagraphs()
            view.needsDisplay = true
            measure(view)
            look(at: view)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            if let view = notification.object as? FieldView { look(at: view) }
        }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        /// Whether the cursor is at the end of a "/" or "@" word.
        private func look(at view: NSTextView) {
            let now = Self.token(in: view.string as NSString, at: view.hasMarkedText() ? nil : view.selectedRange())
            guard now != token else { return }
            token = now
            DispatchQueue.main.async { self.parent.onToken(now) }
        }

        static func token(in text: NSString, at selection: NSRange?) -> FieldToken? {
            guard let selection, selection.length == 0, selection.location != NSNotFound, selection.location <= text.length else { return nil }
            func blank(_ index: Int) -> Bool { UnicodeScalar(text.character(at: index)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false }
            let end = selection.location
            guard end == text.length || blank(end) else { return nil }
            var start = end
            while start > 0, end - start < 200, !blank(start - 1) { start -= 1 }
            let range = NSRange(location: start, length: end - start)
            let word = text.substring(with: range)
            if word.hasPrefix("@"), !word.hasPrefix("@\""), !word.hasPrefix("@/") { return FieldToken(kind: .file, query: String(word.dropFirst()), range: range) }
            if start == 0, word.hasPrefix("/"), !word.dropFirst().contains("/") { return FieldToken(kind: .command, query: String(word.dropFirst()), range: range) }
            return nil
        }

        /// No red lines under names of files, commands and code.
        func textView(_ view: NSTextView, shouldSetSpellingState value: Int, range: NSRange) -> Int {
            guard value != 0 else { return value }
            let text = view.string as NSString
            // The answer to a check can come once the message has been sent, and its text is gone.
            guard range.location != NSNotFound, NSMaxRange(range) <= text.length else { return 0 }
            let blank = CharacterSet.whitespacesAndNewlines
            var start = range.location, end = NSMaxRange(range)
            while start > 0, UnicodeScalar(text.character(at: start - 1)).map(blank.contains) != true { start -= 1 }
            while end < text.length, UnicodeScalar(text.character(at: end)).map(blank.contains) != true { end += 1 }
            guard start < end else { return value }
            let word = text.substring(with: NSRange(location: start, length: end - start)).trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!?()\"'“”"))
            return word.range(of: #"[@/_.\\:=<>{}()\[\]0-9]|\p{Ll}\p{Lu}"#, options: .regularExpression) == nil ? value : 0
        }

        /// Return sends; with Shift or Option it starts a new line. Escape stops Claude. Tab moves on.
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if shift { view.insertNewlineIgnoringFieldEditor(nil); return true }
                if !parent.onKey(.enter) { parent.onSend() }
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                if !parent.onKey(.escape) { parent.onEscape() }
                return true
            case #selector(NSResponder.moveUp(_:)): return parent.onKey(.up)
            case #selector(NSResponder.moveDown(_:)): return parent.onKey(.down)
            case #selector(NSResponder.insertTab(_:)):
                if !parent.onKey(.tab) { view.window?.selectNextKeyView(view) }
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                // As in Claude Code; with VoiceOver on it stays the way back to the last control.
                if let act = parent.onBacktab, !NSWorkspace.shared.isVoiceOverEnabled { act() } else { view.window?.selectPreviousKeyView(view) }
                return true
            default: return false
            }
        }
    }

    final class FieldView: NSTextView {
        var placeholder = ""
        var placeholderColor: NSColor = .placeholderTextColor
        var onFiles: (([URL]) -> Void)?
        var onDropping: ((Bool) -> Void)?
        var onSend: (() -> Void)?
        var onWidth: (() -> Void)?
        /// When a key was last pressed in any of these boxes.
        private(set) static var lastKey = Date.distantPast
        /// Wants the cursor as soon as it's in a window, however long that takes.
        var takesCursor = false

        // MARK: Lines and direction

        private static func style(_ direction: NSWritingDirection, _ size: CGFloat) -> NSParagraphStyle {
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = MessageField.lineHeight(size)
            style.maximumLineHeight = MessageField.lineHeight(size)
            style.baseWritingDirection = direction
            style.alignment = direction == .rightToLeft ? .right : .left
            style.lineBreakMode = .byWordWrapping
            return style
        }

        /// Kept for each size: comparing with them is how an unchanged paragraph is left alone.
        private var styles: (size: CGFloat, leftToRight: NSParagraphStyle, rightToLeft: NSParagraphStyle)?
        private var leftToRight: NSParagraphStyle { sized.leftToRight }
        private var rightToLeft: NSParagraphStyle { sized.rightToLeft }
        private var sized: (size: CGFloat, leftToRight: NSParagraphStyle, rightToLeft: NSParagraphStyle) {
            let size = font?.pointSize ?? Theme.bodySize
            if let styles, styles.size == size { return styles }
            let made = (size, Self.style(.leftToRight, size), Self.style(.rightToLeft, size))
            styles = made
            return made
        }

        /// Each paragraph reads from the side its first letter does. One with no letters yet follows
        /// the paragraph above it, and an empty box follows the keyboard.
        func setParagraphs() {
            guard let storage = textStorage, !hasMarkedText() else { return }
            let text = storage.string as NSString
            var direction: NSWritingDirection = Self.keyboardIsRightToLeft && Self.direction(of: storage.string) == nil ? .rightToLeft : .leftToRight
            var start = 0
            var changed = false
            while start < text.length {
                let range = text.paragraphRange(for: NSRange(location: start, length: 0))
                if let own = Self.direction(of: text.substring(with: range)) { direction = own }
                let style = direction == .rightToLeft ? rightToLeft : leftToRight
                if (storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle) != style {
                    if !changed { storage.beginEditing(); changed = true }
                    storage.addAttribute(.paragraphStyle, value: style, range: range)
                }
                start = NSMaxRange(range)
            }
            if changed { storage.endEditing() }
            let style = direction == .rightToLeft ? rightToLeft : leftToRight
            defaultParagraphStyle = style
            typingAttributes[.paragraphStyle] = style
        }

        /// The side the first letter reads from; nil with no letters.
        private static func direction(of text: String) -> NSWritingDirection? {
            for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
                let right = (0x0590...0x08FF).contains(scalar.value) || (0xFB1D...0xFDFF).contains(scalar.value) || (0xFE70...0xFEFF).contains(scalar.value)
                return right ? .rightToLeft : .leftToRight
            }
            return nil
        }

        private static var keyboardIsRightToLeft: Bool {
            guard let language = NSTextInputContext.current?.selectedKeyboardInputSource.flatMap(KeyboardLanguage.of) else { return false }
            return Locale.Language(identifier: language).characterDirection == .rightToLeft
        }

        /// The keyboard changed language: an empty box moves its cursor to that side.
        @objc private func keyboardChanged() { if string.isEmpty { setParagraphs(); needsDisplay = true } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil)
            if let window {
                if takesCursor {
                    takesCursor = false
                    DispatchQueue.main.async { [weak self] in if let self, self.window === window { window.makeFirstResponder(self) } }
                }
                NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged), name: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil)
            }
        }

        override func becomeFirstResponder() -> Bool {
            defer { keyboardChanged() }
            return super.becomeFirstResponder()
        }

        override func setFrameSize(_ size: NSSize) {
            let was = frame.width
            super.setFrameSize(size)
            if abs(was - size.width) > 0.5 { onWidth?() }
        }

        /// A fixed line height puts its extra space above the letters: this brings them back to the middle.
        override var textContainerOrigin: NSPoint { NSPoint(x: 0, y: MessageField.inset - 1.5) }

        override func draw(_ rect: NSRect) {
            super.draw(rect)
            guard string.isEmpty, !hasMarkedText() else { return }
            let style = (defaultParagraphStyle ?? leftToRight).mutableCopy() as! NSMutableParagraphStyle
            style.lineBreakMode = .byTruncatingTail
            placeholder.draw(in: NSRect(x: 0, y: textContainerOrigin.y, width: bounds.width, height: MessageField.lineHeight(font?.pointSize ?? Theme.bodySize)),
                             withAttributes: [.font: font ?? .systemFont(ofSize: Theme.bodySize), .foregroundColor: placeholderColor, .paragraphStyle: style])
        }

        override func keyDown(with event: NSEvent) {
            Self.lastKey = Date()
            super.keyDown(with: event)
        }

        // MARK: Files

        private func take(_ board: NSPasteboard) -> Bool {
            if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
                onFiles?(urls)
                return true
            }
            guard board.string(forType: .string) == nil, let picture = PastedPicture.save(from: board) else { return false }
            onFiles?([picture])
            return true
        }

        private func holdsFiles(_ drag: any NSDraggingInfo) -> Bool {
            drag.draggingPasteboard.availableType(from: [.fileURL]) != nil
                || (drag.draggingPasteboard.availableType(from: [.string]) == nil && drag.draggingPasteboard.availableType(from: [.png, .tiff]) != nil)
        }

        /// Where Paste reads from; tests have one of their own.
        var board = NSPasteboard.general

        override func paste(_ sender: Any?) { if !take(board) { pasteAsPlainText(sender) } }

        /// By itself macOS greys Paste out, and ⌘V with it, when there's no text to paste: a screenshot
        /// is only a picture, and a copied file only a file.
        override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            if item.action == #selector(paste(_:)) { return isEditable && board.availableType(from: [.string, .fileURL, .png, .tiff]) != nil }
            return super.validateUserInterfaceItem(item)
        }

        override func draggingEntered(_ drag: any NSDraggingInfo) -> NSDragOperation {
            guard holdsFiles(drag) else { return super.draggingEntered(drag) }
            onDropping?(true)
            return .copy
        }

        override func draggingUpdated(_ drag: any NSDraggingInfo) -> NSDragOperation { holdsFiles(drag) ? .copy : super.draggingUpdated(drag) }

        override func draggingExited(_ drag: (any NSDraggingInfo)?) {
            onDropping?(false)
            super.draggingExited(drag)
        }

        override func performDragOperation(_ drag: any NSDraggingInfo) -> Bool {
            onDropping?(false)
            return (holdsFiles(drag) && take(drag.draggingPasteboard)) || super.performDragOperation(drag)
        }

        /// ⌘Return sends too.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if window?.firstResponder === self, event.keyCode == 36, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
                onSend?()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }
}

/// The language a keyboard layout types, such as "ar".
@MainActor
private enum KeyboardLanguage {
    static func of(_ source: String) -> String? {
        if let known = names[source] { return known }
        let found = NSTextInputContext.localizedName(forInputSource: source).map { name in
            // Layout ids name themselves: com.apple.keylayout.Arabic-PC, …Hebrew, …Persian-ISIRI2901.
            let text = source + " " + name
            return ["Arabic": "ar", "العربية": "ar", "Hebrew": "he", "Persian": "fa", "Urdu": "ur", "Uyghur": "ug", "Pashto": "ps", "Dari": "fa", "Sindhi": "sd", "Kurdish-Sorani": "ckb"]
                .first { text.contains($0.key) }?.value ?? "en"
        } ?? "en"
        names[source] = found
        return found
    }

    private static var names: [String: String] = [:]
}

/// A pasted picture becomes a file, since a message to Claude Code names files.
enum PastedPicture {
    static func save(from board: NSPasteboard) -> URL? {
        // A copied screenshot is a PNG already: making it again would hold the window up.
        guard let png = board.data(forType: .png) ?? NSImage(pasteboard: board)?.tiffRepresentation
            .flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) else { return nil }
        guard let file = newFile(named: "picture") else { return nil }
        return (try? PrivateFile.write(png, to: file)) == nil ? nil : file
    }

    /// Somewhere private for a picture that has no file of its own.
    static func newFile(named name: String) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Lanes pictures", isDirectory: true)
        guard (try? AppPaths.ensurePrivateDirectory(folder)) != nil else { return nil }
        return folder.appendingPathComponent("\(name)-\(UUID().uuidString.prefix(8)).png")
    }

    static var onClipboard: Bool {
        let board = NSPasteboard.general
        return board.availableType(from: [.string, .fileURL]) == nil && board.availableType(from: [.png, .tiff]) != nil
    }
}
