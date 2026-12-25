import SwiftUI
import AppKit
import LanesCore

/// Every file changed in the conversation, one under the other. A file's name folds it away; the
/// arrows (or ⌃⌘↓ and ⌃⌘↑) go from change to change. A line's number turns into a plus under the
/// pointer: it opens a box for a comment on that line, and the comments go to Claude together.
struct ChangesPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.lanesGlass) private var glass
    /// The file to start at, if it was opened for one.
    let path: String?
    let content: PanelContent
    let chat: ChatStore
    let shown: Bool
    @State private var folded: Set<String> = []
    @State private var place: Place?

    /// A changed stretch of a file, by its first line.
    private struct Place: Hashable { let path: String; let line: Int }

    var body: some View {
        let changes = chat.changes
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                PaneBar(chat: chat, content: content) {
                    HStack(spacing: 8) {
                        Text(changes.count == 1 ? "1 file" : "\(changes.count) files").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1)
                        LineCounts(added: changes.reduce(0) { $0 + $1.added }, removed: changes.reduce(0) { $0 + $1.removed })
                    }
                } actions: {
                    if !changes.isEmpty {
                        if let place, let change = changes.first(where: { $0.path == place.path }), change.lines.indices.contains(place.line) {
                            Button { chat.startComment(on: change, at: place.line) } label: { Image(systemName: "plus.bubble") }
                                .buttonStyle(PaneButtonStyle()).keyboardShortcut("m", modifiers: [.command, .control]).disabled(!shown)
                                .help("Comment on this change (⌃⌘M)").accessibilityLabel("Comment on this change")
                        }
                        Button { go(-1, proxy) } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(PaneButtonStyle()).keyboardShortcut(.upArrow, modifiers: [.command, .control]).disabled(!shown)
                            .help("Previous change (⌃⌘↑)").accessibilityLabel("Previous change")
                        Button { go(1, proxy) } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(PaneButtonStyle()).keyboardShortcut(.downArrow, modifiers: [.command, .control]).disabled(!shown)
                            .help("Next change (⌃⌘↓)").accessibilityLabel("Next change")
                        let all = folded.count == changes.count
                        Button { fold(all ? [] : Set(changes.map(\.path))) } label: { Image(systemName: all ? "rectangle.expand.vertical" : "rectangle.compress.vertical") }
                            .buttonStyle(PaneButtonStyle()).help(all ? "Open every file" : "Fold every file into a list").accessibilityLabel(all ? "Open every file" : "Fold every file")
                    }
                }
                if changes.isEmpty {
                    PaneMessage(title: "No changes yet", detail: "Files Claude edits in this conversation show here.") {}
                } else {
                    ScrollView {
                        // The file's name stays at the top while its lines pass (not over glass, where they'd show through it).
                        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: glass ? [] : .sectionHeaders) {
                            ForEach(changes, id: \.path) { change in
                                Section {
                                    if !folded.contains(change.path) { lines(change) }
                                } header: {
                                    FileHeader(change: change, name: name(change.path), folded: folded.contains(change.path)) {
                                        fold(folded.symmetricDifference([change.path]))
                                    } open: {
                                        chat.panel = .file(ArtifactLink(title: (change.path as NSString).lastPathComponent, path: change.path))
                                    }
                                }
                                .id(change.path)
                            }
                        }
                        .padding(.bottom, 12)
                    }
                    CommentsBar(chat: chat, shown: shown)
                }
            }
            .onChange(of: path, initial: true) { _, path in if let path { proxy.scrollTo(path, anchor: .top) } }
        }
    }

    @ViewBuilder private func lines(_ change: FileChange) -> some View {
        let language = (change.path as NSString).pathExtension
        let mine = chat.comments.filter { $0.path == change.path }, placed = Dictionary(grouping: mine) { $0.place(in: change) }
        // Claude has changed the line since: what was said about it still goes with the rest.
        ForEach(placed[nil] ?? []) { comment in
            VStack(alignment: .leading, spacing: 5) {
                Text(comment.number.map { "On line \($0), which has changed since" } ?? "On a line that has changed since").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
                CommentRow(comment: comment) { chat.comments.removeAll { $0.id == comment.id } }
            }
            .padding(.leading, 36).padding(.trailing, 12).padding(.vertical, 6)
        }
        ForEach(change.lines.indices, id: \.self) { index in
            VStack(alignment: .leading, spacing: 0) {
                DiffLine(change: change, index: index, language: language, marked: place == Place(path: change.path, line: index))
                    .modifier(TakesComments(act: change.lines[index].kind == .gap ? nil : { chat.startComment(on: change, at: index) }))
                LineTalk(change: change, index: index, comments: placed[index] ?? [], chat: chat)
            }
            .id(Place(path: change.path, line: index))
        }
        Color.clear.frame(height: 10)
    }

    /// Its place in the project, or its whole path when it's elsewhere.
    private func name(_ path: String) -> String {
        if let folder = model.folder(of: chat.id) {
            for root in [folder.path, ProjectKey.realPath(folder).path] where path.hasPrefix(root + "/") { return String(path.dropFirst(root.count + 1)) }
        }
        return model.paths.displayPath(path)
    }

    private func fold(_ paths: Set<String>) { withAnimation(.easeOut(duration: 0.15)) { folded = paths } }

    /// To the next changed stretch, or the one before.
    private func go(_ step: Int, _ proxy: ScrollViewProxy) {
        let places = chat.changes.flatMap { change in
            change.lines.indices.filter { change.lines[$0].isChange && ($0 == 0 || !change.lines[$0 - 1].isChange) }.map { Place(path: change.path, line: $0) }
        }
        guard !places.isEmpty else { return }
        let now = place.flatMap(places.firstIndex)
        let next = places[now.map { ($0 + step + places.count) % places.count } ?? (step > 0 ? 0 : places.count - 1)]
        folded.remove(next.path)
        place = next
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(next, anchor: .init(x: 0, y: 0.3)) }
    }
}

private struct FileHeader: View {
    let change: FileChange
    let name: String
    let folded: Bool
    let toggle: () -> Void
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.inkTertiary)
                        .rotationEffect(.degrees(folded ? 0 : 90)).frame(width: 10)
                    Text(Redaction.text(name)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.head)
                    if change.isNew { Text("new").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary) }
                    Spacer(minLength: 8)
                    LineCounts(added: change.added, removed: change.removed)
                }
                .padding(.leading, 12).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(folded ? "Show the changes in \(name)" : "Fold \(name) away")
            Button(action: open) { Image(systemName: "arrow.up.right") }
                .buttonStyle(PaneButtonStyle()).help("Open the file").accessibilityLabel("Open \(name)")
                .padding(.horizontal, 6)
        }
        .frame(height: 32)
        .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear))
        .background(Theme.surface)
        .onHover { hovering = $0 }
    }
}

/// The lines one edit, or several, changed in a file, for a step in the chat.
struct DiffView: View {
    let change: FileChange
    var limit = 4_000
    @State private var all = false

    var body: some View {
        let count = all ? change.lines.count : min(limit, change.lines.count)
        VStack(alignment: .leading, spacing: 0) {
            DiffText(change: change, count: min(count, 400)).equatable()
            // One text that long would be left empty by macOS: the rest in pieces.
            ForEach(Array(stride(from: 400, to: count, by: 400)), id: \.self) { from in
                DiffText(change: FileChange(path: change.path, isNew: change.isNew, lines: Array(change.lines[from..<min(count, from + 400)])), count: 400).equatable()
            }
            if count < change.lines.count {
                Button("Show \(change.lines.count - count) more lines") { all = true }.buttonStyle(PaneButtonStyle()).padding(6)
            }
        }
        .padding(.vertical, 6)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
    }
}

/// One line of a file's changes: a thin edge and a tint when it was added or removed, its number,
/// and the words that differ from the line it replaced a shade stronger.
private struct DiffLine: View {
    @Environment(\.lanesMatrix) private var matrix
    let change: FileChange
    let index: Int
    let language: String
    /// Just gone to with the arrows.
    var marked = false

    var body: some View {
        let line = change.lines[index]
        if line.kind == .gap {
            Text("⋯").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 52).frame(height: 20)
                .background(Theme.hover)
                .accessibilityLabel("Unchanged lines left out")
        } else {
            let tint: Theme.Adaptive? = line.kind == .added ? Theme.good : line.kind == .removed ? Theme.danger : nil
            HStack(alignment: .top, spacing: 0) {
                Rectangle().fill(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.clear)).frame(width: marked ? 5 : 3)
                Text(line.number.map(String.init) ?? "").foregroundStyle(tint.map { AnyShapeStyle($0.opacity(0.9)) } ?? AnyShapeStyle(Theme.inkTertiary))
                    .frame(width: marked ? 31 : 33, alignment: .trailing).padding(.vertical, 2)
                Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ").foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.clear))
                    .frame(width: 20).padding(.vertical, 2)
                Text(words(line)).foregroundStyle(line.kind == .same ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.ink))
                    .lineSpacing(2).lineLimit(6).textSelection(.enabled)
                    .padding(.vertical, 2)
                Spacer(minLength: 12)
            }
            .font(.system(size: 12, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(tint.map { AnyShapeStyle($0.opacity(marked ? 0.27 : 0.17)) } ?? AnyShapeStyle(.clear))
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement(children: .combine)
            .accessibilityLabel((line.kind == .added ? "Added: " : line.kind == .removed ? "Removed: " : "") + line.text)
        }
    }

    private func words(_ line: FileChange.Line) -> AttributedString {
        // A very long line (minified code) shows its start.
        let text = Redaction.text(line.text.isEmpty ? " " : line.text.count > 600 ? line.text.prefix(600) + "…" : line.text)
        var out = matrix ? AttributedString(text) : CodeInk.line(text, language: language)
        if line.isChange, text == line.text, let part = change.differs(at: index), let range = Range(part, in: out) {
            out[range].backgroundColor = Color(nsColor: NSColor(name: nil) { look in
                let dark = look.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return NSColor(hex: line.kind == .added ? (dark ? 0x5FC58A : 0x2B7D4F) : (dark ? 0xE8695F : 0xC0392B)).withAlphaComponent(dark ? 0.3 : 0.2)
            })
        }
        return out
    }
}

private extension FileChange.Line {
    var isChange: Bool { kind == .added || kind == .removed }
}

extension FileChange {
    /// What's different between a changed line and the one it replaced, when most of it is the same.
    func differs(at index: Int) -> Range<String.Index>? {
        guard let other = counterpart(of: index) else { return nil }
        let mine = lines[index].text, theirs = lines[other].text
        let start = mine.commonPrefix(with: theirs, options: .literal).count
        let rest = min(mine.count, theirs.count) - start
        let end = min(rest, String(mine.reversed()).commonPrefix(with: String(theirs.reversed()), options: .literal).count)
        let same = mine.prefix(start).filter { !$0.isWhitespace }.count + mine.suffix(end).filter { !$0.isWhitespace }.count
        guard same * 2 >= mine.filter({ !$0.isWhitespace }).count, start + end < mine.count else { return nil }
        return mine.index(mine.startIndex, offsetBy: start)..<mine.index(mine.endIndex, offsetBy: -end)
    }

    /// Lines replaced one for one: the first removed goes with the first added, and so on.
    private func counterpart(of index: Int) -> Int? {
        let kind = lines[index].kind
        var first = index
        while first > 0, lines[first - 1].kind == kind, index - first < 40 { first -= 1 }
        var last = index
        while last + 1 < lines.count, lines[last + 1].kind == kind, last - index < 40 { last += 1 }
        let count = last - first + 1
        let otherFirst = kind == .removed ? last + 1 : first - count
        let other: Line.Kind = kind == .removed ? .added : .removed
        guard otherFirst >= 0, otherFirst + count <= lines.count, (otherFirst..<(otherFirst + count)).allSatisfy({ lines[$0].kind == other }) else { return nil }
        // Only when the other side has as many, no more.
        let beyond = kind == .removed ? otherFirst + count : otherFirst - 1
        guard !lines.indices.contains(beyond) || lines[beyond].kind != other else { return nil }
        return otherFirst + index - first
    }
}
