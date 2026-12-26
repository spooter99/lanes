import SwiftUI
import AppKit
import LanesCore

/// Claude's Markdown, drawn with the Mac's own text: selectable, and each block reads from the
/// side its own language does.
struct MarkdownView: View, Equatable {
    let text: String
    /// nil: the chat's own size.
    var size: CGFloat?
    var lineSpacing: CGFloat = 4.5

    static func == (a: MarkdownView, b: MarkdownView) -> Bool { a.text == b.text && a.size == b.size && a.lineSpacing == b.lineSpacing }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.lanesPurple) private var purple
    @Environment(\.lanesMatrix) private var matrix
    @Environment(\.proseFolder) private var folder
    @Environment(\.chatTextSize) private var usual

    var body: some View {
        MarkdownBlocks(parts: MarkdownParts.parts(text),
                       style: ProseStyle(size: size ?? usual, lineSpacing: lineSpacing, dark: scheme == .dark, purple: purple, matrix: matrix, folder: folder))
    }
}

/// The reply being written, as far as it's out. It reads the words itself, so nothing around it is
/// drawn again as they come, and only its last block is ever set again.
struct LiveReply: View {
    let chat: ChatStore
    @State private var reader = Reader()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.lanesPurple) private var purple
    @Environment(\.lanesMatrix) private var matrix
    @Environment(\.proseFolder) private var folder
    @Environment(\.chatTextSize) private var size

    /// What it has read so far, outside the view's state: reading on doesn't draw anything again.
    private final class Reader { var markdown = GrowingMarkdown() }

    var body: some View {
        let blocks = reader.markdown.blocks(chat.liveWords ?? "")
        MarkdownBlocks(parts: MarkdownParts.parts(blocks.dropLast()) + MarkdownParts.parts(blocks.suffix(1)),
                       style: ProseStyle(size: size, dark: scheme == .dark, purple: purple, matrix: matrix, folder: folder, kept: false))
    }
}

/// A reply split into what's drawn in one go: runs of text, and the blocks between them.
@MainActor
private enum MarkdownParts {
    enum Part {
        case prose([ChatMarkdown.Block])
        case other(ChatMarkdown.Block)

        var first: ChatMarkdown.Block { switch self { case .prose(let blocks): blocks[0]; case .other(let block): block } }
        var last: ChatMarkdown.Block { switch self { case .prose(let blocks): blocks[blocks.count - 1]; case .other(let block): block } }
    }

    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 600; return c }()
    private final class Box { let value: [Part]; init(_ value: [Part]) { self.value = value } }

    static func parts(_ text: String) -> [Part] {
        if let kept = cache.object(forKey: text as NSString) { return kept.value }
        let made = parts(ChatMarkdown.blocks(text))
        cache.setObject(Box(made), forKey: text as NSString)
        return made
    }

    /// Text goes on in one piece, for selecting across it, up to about a screen and a half: macOS
    /// leaves a text view much taller than the window empty.
    static func parts(_ blocks: some Sequence<ChatMarkdown.Block>) -> [Part] {
        var out: [Part] = [], prose: [ChatMarkdown.Block] = [], length = 0
        for block in blocks {
            switch block {
            case .heading, .paragraph, .list:
                if !prose.isEmpty, length + block.length > 4_000 { out.append(.prose(prose)); prose = []; length = 0 }
                prose.append(block)
                length += block.length
            default:
                if !prose.isEmpty { out.append(.prose(prose)); prose = [] }
                out.append(.other(block))
            }
        }
        if !prose.isEmpty { out.append(.prose(prose)) }
        return out
    }
}

private extension ChatMarkdown.Block {
    /// About how much text it is.
    var length: Int {
        switch self {
        case .heading(_, let text), .paragraph(let text): text.utf8.count
        case .list(let items): items.reduce(0) { $0 + $1.text.utf8.count + 40 }
        default: 0
        }
    }

    var isProse: Bool { switch self { case .heading, .paragraph, .list: true; default: false } }
}

private struct MarkdownBlocks: View {
    let parts: [MarkdownParts.Part]
    let style: ProseStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(parts.indices, id: \.self) { index in
                view(parts[index], isLast: index == parts.count - 1).padding(.top, index == 0 ? 0 : space(parts[index - 1].last, parts[index].first))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func space(_ above: ChatMarkdown.Block, _ below: ChatMarkdown.Block) -> CGFloat {
        if case .heading = below { return Prose.space(after: above, before: below, style) }
        if above.isProse, below.isProse { return Prose.space(after: above, before: below, style) }
        if case .heading = above { return (style.size * 0.6).rounded() }
        return (style.size * 0.86).rounded()
    }

    /// Only the last part of a reply still being written changes.
    private func settled(_ isLast: Bool) -> ProseStyle {
        var style = style
        style.kept = style.kept || !isLast
        return style
    }

    @ViewBuilder private func view(_ part: MarkdownParts.Part, isLast: Bool) -> some View {
        switch part {
        case .prose(let blocks): ProseText(blocks: blocks, style: settled(isLast)).equatable().padding(.horizontal, -ProseText.side)
        // Each compares itself first: with every word of a reply being written, only its last block is new.
        case .other(.code(let language, let code)): CodeBlock(language: language, code: code, size: style.size - 2).equatable()
        case .other(.table(let header, let rows, let alignments)): TableBlock(header: header, rows: rows, alignments: alignments, style: style).equatable()
        case .other(.quote(let inner)): QuoteBlock(inner: inner, style: style).equatable()
        case .other(.rule): Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 6)
        case .other: EmptyView()
        }
    }
}

private struct QuoteBlock: View, Equatable {
    let inner: [ChatMarkdown.Block]
    let style: ProseStyle

    var body: some View {
        let rtl = inner.first.map { if case .paragraph(let text) = $0 { return TextDirection.isRightToLeft(text) } else { return false } } ?? false
        let quiet = quietly
        AnyView(MarkdownBlocks(parts: MarkdownParts.parts(inner), style: quiet))
            .padding(.leading, 14)
            .overlay(alignment: .leading) { Capsule().fill(Theme.selected).frame(width: 3) }
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }

    private var quietly: ProseStyle {
        var style = style
        style.quiet = true
        return style
    }
}

// MARK: Tables

/// A table as wide as what's in it: small ones stay small, and long cells wrap when there isn't room.
private struct TableBlock: View, Equatable {
    let header: [String]
    let rows: [[String]]
    let alignments: [ChatMarkdown.Alignment]
    let style: ProseStyle
    nonisolated static func == (a: TableBlock, b: TableBlock) -> Bool { a.style == b.style && a.header == b.header && a.rows == b.rows && a.alignments == b.alignments }
    @State private var all = false
    @State private var hovering = false
    private static let most = 40

    var body: some View {
        let rtl = TextDirection.isRightToLeft(header + (rows.first ?? []))
        let shown = all || rows.count <= Self.most + 5 ? rows : Array(rows.prefix(Self.most))
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                grid(shown, rtl, wide: false)
                ScrollView(.horizontal, showsIndicators: false) { grid(shown, rtl, wide: true) }
            }
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            if shown.count < rows.count {
                Button("Show \(rows.count - shown.count) more rows") { all = true }.buttonStyle(QuietLinkStyle())
            }
        }
        // On the table's corner, over the space beside a short heading.
        .overlay(alignment: rtl ? .topLeading : .topTrailing) {
            CopyIcon(text: cells, what: "Copy the table, for a spreadsheet").background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(5).opacity(hovering ? 1 : 0)
        }
        .onHover { hovering = $0 }
        .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
        .contextMenu {
            Button("Copy Table") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(cells, forType: .string)
            }
        }
    }

    private var cells: String {
        ([header] + rows).map { $0.map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\t") }.joined(separator: "\n")
    }

    private func grid(_ rows: [[String]], _ rtl: Bool, wide: Bool) -> some View {
        TableLayout(columns: header.count, wide: wide) {
            ForEach(0..<(header.count * (rows.count + 1)), id: \.self) { index in
                let row = index / header.count, column = index % header.count
                TableCell(text: row == 0 ? header[column] : rows[row - 1][column], alignment: alignments[column], size: style.size - 1, rtl: rtl,
                          isHeader: row == 0, isLast: row == rows.count, isFirst: column == 0)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }
}

private struct TableCell: View {
    let text: String
    let alignment: ChatMarkdown.Alignment
    let size: CGFloat
    /// The table's own side; a cell in another language still reads its own way.
    let rtl: Bool
    let isHeader: Bool
    let isLast: Bool
    let isFirst: Bool

    var body: some View {
        let reads = TextDirection.reads(text)
        let side: Alignment = alignment == .trailing ? .topTrailing : alignment == .center ? .top : .topLeading
        Text(InlineMarkdown.attributed(text, size: reads == true ? size + 1 : size))
            .font(.system(size: reads == true ? size + 1 : size, weight: isHeader ? .semibold : .regular)).lineSpacing(3)
            .monospacedDigit()
            .foregroundStyle(isHeader ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.ink.opacity(0.88)))
            .multilineTextAlignment(textSide(reads ?? rtl))
            .textSelection(.enabled)
            .environment(\.layoutDirection, (reads ?? rtl) ? .rightToLeft : .leftToRight)
            .padding(.horizontal, 13).padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side)
            .background(isHeader ? AnyShapeStyle(Theme.surface) : AnyShapeStyle(.clear))
            .overlay(alignment: .bottom) { if !isLast { Rectangle().fill(Theme.line.opacity(0.8)).frame(height: 1) } }
            .overlay(alignment: .leading) { if !isFirst { Rectangle().fill(Theme.line.opacity(0.5)).frame(width: 1) } }
    }

    /// Which side wrapped lines keep to, said from the text's own direction.
    private func textSide(_ reads: Bool) -> TextAlignment {
        if alignment == .center { return .center }
        return (alignment == .trailing) == (reads == rtl) ? .trailing : .leading
    }
}

/// Columns as wide as their longest cell while they fit; otherwise the long ones share what's left.
private struct TableLayout: Layout {
    let columns: Int
    /// In a scroll view: any width will do, so columns only wrap very long cells.
    let wide: Bool
    private static let least: CGFloat = 84, most: CGFloat = 340

    struct Cache {
        var natural: [CGFloat]
        var heights: [CGFloat: [CGFloat]] = [:]
    }

    func makeCache(subviews: Subviews) -> Cache {
        var natural = [CGFloat](repeating: 0, count: columns)
        for (index, view) in subviews.enumerated() {
            natural[index % columns] = max(natural[index % columns], ceil(view.sizeThatFits(.unspecified).width))
        }
        return Cache(natural: natural)
    }

    private func widths(_ available: CGFloat?, _ cache: Cache) -> [CGFloat] {
        let natural = cache.natural
        guard let available, available.isFinite, !wide else { return natural.map { min($0, wide ? Self.most : Self.least) } }
        guard natural.reduce(0, +) > available else { return natural }
        // Short columns keep their width; the rest share, longer ones getting more.
        var widths = natural, left = available, open = Array(natural.indices)
        while true {
            let fair = left / CGFloat(max(1, open.count))
            let settled = open.filter { natural[$0] <= fair }
            guard !settled.isEmpty, settled.count < open.count else { break }
            left -= settled.reduce(0) { $0 + natural[$1] }
            open.removeAll(where: settled.contains)
        }
        let weights = open.map { sqrt(natural[$0]) }, total = weights.reduce(0, +)
        for (n, column) in open.enumerated() { widths[column] = (left * weights[n] / max(1, total)).rounded(.down) }
        return widths
    }

    private func heights(_ widths: [CGFloat], _ subviews: Subviews, _ cache: inout Cache) -> [CGFloat] {
        let total = widths.reduce(0, +)
        if let known = cache.heights[total] { return known }
        var heights = [CGFloat](repeating: 0, count: (subviews.count + columns - 1) / columns)
        for (index, view) in subviews.enumerated() {
            let height = view.sizeThatFits(.init(width: widths[index % columns], height: nil)).height
            heights[index / columns] = max(heights[index / columns], ceil(height))
        }
        cache.heights[total] = heights
        return heights
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let widths = widths(proposal.width, cache)
        return CGSize(width: widths.reduce(0, +), height: heights(widths, subviews, &cache).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let widths = widths(wide ? nil : bounds.width, cache), heights = heights(widths, subviews, &cache)
        var y = bounds.minY
        for row in heights.indices {
            var x = bounds.minX
            for column in 0..<columns where row * columns + column < subviews.count {
                subviews[row * columns + column].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: .init(width: widths[column], height: heights[row]))
                x += widths[column]
            }
            y += heights[row]
        }
    }
}

// MARK: Inline text and code

/// Bold, links and code inside a line. Kept, since the same lines draw again and again.
@MainActor
enum InlineMarkdown {
    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 3_000; return c }()
    private final class Box { let value: AttributedString; init(_ value: AttributedString) { self.value = value } }

    static func attributed(_ text: String, size: CGFloat) -> AttributedString {
        let key = "\(size)|\(text)" as NSString
        if let kept = cache.object(forKey: key) { return kept.value }
        let shownText = Redaction.text(text)
        var out = (try? AttributedString(markdown: shownText, options: .init(allowsExtendedAttributes: false, interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                                             failurePolicy: .returnPartiallyParsedIfPossible))) ?? AttributedString(shownText)
        for run in out.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                out[run.range].font = .system(size: size - 1, design: .monospaced)
            }
            if run.link != nil { out[run.range].underlineStyle = .single }
        }
        cache.setObject(Box(out), forKey: key)
        return out
    }
}

/// Code, with its language and, under the pointer, Copy. Always left to right.
struct CodeBlock: View, Equatable {
    let language: String
    let code: String
    var size: CGFloat = 12
    nonisolated static func == (a: CodeBlock, b: CodeBlock) -> Bool { a.language == b.language && a.size == b.size && a.code == b.code }
    @State private var hovering = false
    @State private var all = false
    private static let most = 200, widest = 2_000

    var body: some View {
        // Very long code in one piece is slow, and macOS leaves its end empty.
        let count = code.utf8.lazy.filter { $0 == 0x0A }.count + 1
        let shown = Self.shown(code, lines: count > Self.most + 40 ? Self.most : count), cut = shown.utf8.count != code.utf8.count
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(Self.name(language)).font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary)
                Spacer()
                HStack(spacing: 0) {
                    Button(action: save) { Image(systemName: "square.and.arrow.down") }
                        .buttonStyle(RowIconStyle()).help("Save it as a file").accessibilityLabel("Save as a file")
                    CopyIcon(text: code)
                }
                .opacity(hovering ? 1 : 0)
            }
            .padding(.leading, 14).padding(.trailing, 6).frame(height: 30)
            if all {
                CodeFile(text: Redaction.text(code), language: language).frame(height: 480).padding(.bottom, 8)
            } else {
                ViewThatFits(in: .horizontal) {
                    CodeText(code: shown, language: language, size: size).padding(.horizontal, 14)
                    ScrollView(.horizontal, showsIndicators: false) { CodeText(code: shown, language: language, size: size).padding(.horizontal, 14) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, cut ? 8 : 13)
                if cut { Button(count > Self.most ? "Show all \(count.formatted()) lines" : "Show all of it") { all = true }.buttonStyle(QuietLinkStyle()).padding(.horizontal, 14).padding(.bottom, 12) }
            }
        }
        .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .environment(\.layoutDirection, .leftToRight)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Copy Code") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string) }
            Button("Save as a File…", action: save)
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "code." + Self.ending(language)
        panel.isExtensionHidden = false
        panel.allowsOtherFileTypes = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Data((code.hasSuffix("\n") ? code : code + "\n").utf8).write(to: url, options: .atomic) } catch { AppModel.shared.banner = "The code couldn't be saved: \(error.localizedDescription)" }
    }

    /// The file ending for a language, which is often its short name.
    private static func ending(_ language: String) -> String {
        let known = ["typescript": "ts", "javascript": "js", "python": "py", "ruby": "rb", "bash": "sh", "zsh": "sh", "shell": "sh", "console": "sh", "yaml": "yml", "markdown": "md",
                     "rust": "rs", "kotlin": "kt", "objc": "m", "graphql": "graphql", "jsonc": "json", "": "txt", "text": "txt", "csharp": "cs", "c++": "cpp", "golang": "go"]
        let name = language.lowercased()
        return known[name] ?? (name.count <= 5 && name.allSatisfy { $0.isLetter || $0.isNumber } ? name : ["swift", "scala", "elixir"].contains(name) ? name : "txt")
    }

    /// The first lines, and the start of any that's far too wide to read (a file squeezed onto one line).
    private static func shown(_ code: String, lines most: Int) -> String {
        let lines = code.split(separator: "\n", maxSplits: most, omittingEmptySubsequences: false).prefix(most)
        guard lines.count < most || code.utf8.count > widest else { return code }
        return lines.map { $0.utf8.count > widest ? $0.prefix(widest) + " …" : $0 }.joined(separator: "\n")
    }

    /// The languages people know, as they're written.
    private static func name(_ language: String) -> String {
        let known = ["ts": "TypeScript", "tsx": "TypeScript", "typescript": "TypeScript", "js": "JavaScript", "jsx": "JavaScript", "javascript": "JavaScript", "py": "Python",
                     "rb": "Ruby", "sh": "Shell", "bash": "Shell", "zsh": "Shell", "shell": "Shell", "console": "Shell", "yml": "YAML", "yaml": "YAML", "json": "JSON", "jsonc": "JSON",
                     "html": "HTML", "css": "CSS", "scss": "SCSS", "sql": "SQL", "md": "Markdown", "rs": "Rust", "kt": "Kotlin", "cs": "C#", "cpp": "C++", "objc": "Objective-C",
                     "xml": "XML", "svg": "SVG", "php": "PHP", "toml": "TOML", "graphql": "GraphQL", "": "Text", "txt": "Text", "tex": "TeX"]
        return known[language.lowercased()] ?? language.prefix(1).uppercased() + language.dropFirst()
    }
}

extension Theme {
    /// Behind code and command output in the conversation: one quiet step off the page, with no outline.
    static let well = Adaptive(light: Color(hex: 0xF7F6F3), dark: Color(hex: 0x171716), purpleLight: Color(hex: 0xF6F3FB), purpleDark: Color(hex: 0x1F1929),
                               glass: 0.45, matrix: Color(hex: 0x071207))
}

/// Copies text; the icon turns into a tick for a moment.
struct CopyIcon: View {
    let text: String
    var what = "Copy"
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        } label: { Image(systemName: copied ? "checkmark" : "square.on.square") }
            .buttonStyle(RowIconStyle()).help(copied ? "Copied" : what).accessibilityLabel(copied ? "Copied" : what)
    }
}

/// A small icon button among the conversation's rows.
struct RowIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }
    private struct Styled: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label.font(.system(size: 11, weight: .medium))
                .foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkTertiary))
                .frame(width: 24, height: 22)
                .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Rectangle()).onHover { hovering = $0 }
        }
    }
}

/// Words that do something, without a box: "Show 12 more rows".
struct QuietLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }
    private struct Styled: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label.font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Rectangle()).onHover { hovering = $0 }
        }
    }
}

struct CodeText: View {
    let code: String
    let language: String
    var size: CGFloat = 12.5
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(CodeColours.attributed(Redaction.text(code), language: language, dark: scheme == .dark))
            .font(.system(size: size, design: .monospaced)).lineSpacing(3.5)
            .foregroundStyle(Theme.ink).textSelection(.enabled)
            .fixedSize(horizontal: true, vertical: true)
    }
}

/// Light colouring for any language: comments, text, numbers and the common keywords.
@MainActor
enum CodeColours {
    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 400; return c }()
    private final class Box { let value: AttributedString; init(_ value: AttributedString) { self.value = value } }
    private static let hashComments: Set<String> = ["bash", "sh", "zsh", "shell", "python", "py", "ruby", "rb", "yaml", "yml", "toml", "makefile", "dockerfile", "r", "perl"]
    private static let plain: Set<String> = ["", "text", "txt", "md", "markdown", "log", "output"]
    private static let keywords = "abstract|as|async|await|break|case|catch|class|const|continue|def|default|defer|do|elif|else|enum|export|extends|extension|false|final|fi|finally|fn|for|from|func|function|guard|if|impl|implements|import|in|init|interface|internal|is|lambda|let|match|mut|new|nil|None|not|null|or|and|package|private|protocol|public|pub|return|self|static|struct|super|switch|then|this|throw|throws|trait|true|True|False|try|type|typealias|undefined|use|var|void|where|while|with|yield|SELECT|FROM|WHERE|INSERT|UPDATE|DELETE|JOIN|ORDER|BY|GROUP|LIMIT|AND|OR|NOT|NULL|CREATE|TABLE"

    static func attributed(_ code: String, language raw: String, dark: Bool) -> AttributedString {
        let language = raw.lowercased()
        // Very long code stays plain rather than slow.
        guard !plain.contains(language), code.utf16.count < 30_000 else { return AttributedString(code) }
        let key = "\(dark)|\(language)|\(code)" as NSString
        if let kept = cache.object(forKey: key) { return kept.value }
        let comment = hashComments.contains(language) ? #"#[^\n]*"# : ["html", "xml", "svg"].contains(language) ? #"<!--[\s\S]*?-->"# : #"//[^\n]*|/\*[\s\S]*?\*/"#
        let pattern = "(\(comment))|(\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'|`(?:\\\\.|[^`\\\\])*`)|\\b(\(keywords))\\b|\\b(\\d[\\d_.xa-fA-F]*)\\b"
        let out = NSMutableAttributedString(string: code)
        if let regex = try? NSRegularExpression(pattern: pattern) {
            // Comments, text, keywords, numbers: muted, so code sits as calmly as the words around it.
            let colours: [UInt32] = dark ? [0x7F7C74, 0xA3BE8C, 0xC4A7D7, 0xD8AE7E] : [0x8E8B83, 0x4B7A3D, 0x7E4B9A, 0x9A5B1E]
            regex.enumerateMatches(in: code, range: NSRange(location: 0, length: out.length)) { match, _, _ in
                guard let match else { return }
                for group in 1...4 where match.range(at: group).location != NSNotFound {
                    out.addAttribute(.foregroundColor, value: NSColor(hex: colours[group - 1]), range: match.range(at: group))
                }
            }
        }
        var value = AttributedString(code)
        if let bridged = try? AttributedString(out, including: \.appKit) {
            value = AttributedString()
            for run in bridged.runs {
                var piece = AttributedString(String(bridged[run.range].characters))
                if let colour = run.appKit.foregroundColor { piece.foregroundColor = Color(nsColor: colour) }
                value.append(piece)
            }
        }
        cache.setObject(Box(value), forKey: key)
        return value
    }
}
