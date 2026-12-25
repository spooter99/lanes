import SwiftUI
import AppKit
import LanesCore

/// The lines a step changed, set as one piece of text: quick to make, however many steps are open,
/// and a selection runs across the lines. The changes panel has a row for each line instead, to comment on.
struct DiffText: NSViewRepresentable, Equatable {
    let change: FileChange
    /// How many of its lines show.
    let count: Int
    @Environment(\.colorScheme) private var scheme
    @Environment(\.lanesPurple) private var purple
    @Environment(\.lanesMatrix) private var matrix
    @Environment(ChatStore.self) private var chat: ChatStore?

    nonisolated static func == (a: DiffText, b: DiffText) -> Bool { a.count == b.count && a.change == b.change }

    fileprivate struct Shown: Equatable { let change: FileChange, count: Int, style: ProseStyle }
    final class Coordinator { fileprivate var shown: Shown? }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> ProseView { ProseView.make(side: 0) }

    func updateNSView(_ view: ProseView, context: Context) {
        view.chat = chat
        let now = Shown(change: change, count: count, style: ProseStyle(size: 12, dark: scheme == .dark, purple: purple, matrix: matrix))
        guard context.coordinator.shown != now else { return }
        context.coordinator.shown = now
        view.show(Self.text(change, count, now.style), chip: .clear)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ProseView, context: Context) -> CGSize? {
        let width = proposal.width ?? 600
        guard width.isFinite, width > 40 else { return CGSize(width: max(0, min(width, 600)), height: 19) }
        return CGSize(width: width, height: nsView.height(for: width))
    }

    // MARK: Setting it

    private static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    /// The number ends at one place, the sign stands at the next, and the words begin at the third,
    /// wrapped lines too: the same places as in the changes panel.
    private static let paragraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.tabStops = [NSTextTab(textAlignment: .right, location: 36), NSTextTab(textAlignment: .center, location: 46), NSTextTab(textAlignment: .left, location: 56)]
        p.defaultTabInterval = 28
        p.headIndent = 56
        p.minimumLineHeight = 19
        p.maximumLineHeight = 19
        p.baseWritingDirection = .leftToRight
        p.alignment = .left
        return p
    }()

    private static func text(_ change: FileChange, _ count: Int, _ style: ProseStyle) -> NSAttributedString {
        let language = (change.path as NSString).pathExtension, out = NSMutableAttributedString()
        let good = style.color(Theme.good), danger = style.color(Theme.danger), ink = style.color(Theme.ink), quiet = style.color(Theme.inkSecondary), faint = style.color(Theme.inkTertiary)
        for index in 0..<min(count, change.lines.count) {
            let line = change.lines[index], start = out.length
            if line.kind == .gap {
                out.append(NSAttributedString(string: "\t\t\t⋯", attributes: [.foregroundColor: faint, ProseLayout.margin: true]))
            } else {
                let tint = line.kind == .added ? good : line.kind == .removed ? danger : nil
                // Left out when the lines are copied.
                out.append(NSAttributedString(string: "\t\(line.number.map(String.init) ?? "")\t\(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")\t",
                                              attributes: [.foregroundColor: tint ?? faint, ProseLayout.margin: true]))
                let whole = line.text.count <= 600, words = Redaction.text(whole ? line.text : line.text.prefix(600) + "…")
                let piece = NSMutableAttributedString(string: words, attributes: [.foregroundColor: tint == nil ? quiet : ink])
                if !style.matrix { for token in CodeTokens.tokens(in: words, language: language) { piece.addAttribute(.foregroundColor, value: CodeInk.color(token.kind), range: token.range) } }
                if let tint, whole, words == line.text, let part = change.differs(at: index) {
                    piece.addAttribute(.backgroundColor, value: tint.withAlphaComponent(style.dark ? 0.3 : 0.2), range: NSRange(part, in: words))
                }
                out.append(piece)
            }
            if index < min(count, change.lines.count) - 1 { out.append(NSAttributedString(string: "\n")) }
            let tint: (fill: NSColor, edge: NSColor?)? = switch line.kind {
            case .added: (good.withAlphaComponent(0.17), good)
            case .removed: (danger.withAlphaComponent(0.17), danger)
            case .gap: (style.color(Theme.hover), nil)
            case .same: nil
            }
            let row = NSRange(location: start, length: out.length - start)
            if let tint { out.addAttribute(ProseLayout.row, value: ProseLayout.Row(fill: tint.fill, edge: tint.edge), range: row) }
        }
        out.addAttributes([.font: font, .paragraphStyle: paragraph, .baselineOffset: 2], range: NSRange(location: 0, length: out.length))
        return out
    }
}
