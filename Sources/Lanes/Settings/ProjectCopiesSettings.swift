import SwiftUI
import AppKit
import LanesCore

/// Settings > Conversations: the copies of the person's projects that agents worked in, whoever still shows them.
struct ProjectCopiesSettings: View {
    @Environment(AppModel.self) private var model
    /// nil while they're being looked for.
    @State private var copies: [AppModel.FoundCopy]?
    @State private var removing: UUID?
    @State private var busy: UUID?
    @State private var said: String?

    var body: some View {
        PageSection(title: Setting.projectCopies.title, detail: "An agent can work in its own copy of a project, in its .claude/worktrees folder. It stays until you remove it.") {
            RowGroup {
                if let copies {
                    if copies.isEmpty { note("None. They show here once an agent has worked in one.") }
                    ForEach(copies) { one in
                        if one.id != copies.first?.id { RowLine() }
                        CopyRow(found: one, isAsked: removing == one.id, isBusy: busy == one.id) { removing = $0 ? one.id : nil } remove: { remove(one) }
                    }
                } else { note("Looking…") }
            }
            if spent.count > 1, busy == nil {
                HStack(spacing: 10) {
                    let size = spent.compactMap(\.size).reduce(0, +)
                    Text("\(spent.count) of these have nothing in them that your projects don't: \(size.formatted(.byteCount(style: .file))).").font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineLimit(2)
                    Spacer(minLength: 8)
                    Button("Remove those \(spent.count)") { clear() }.buttonStyle(QuietButtonStyle(compact: true)).help("Those whose chat is gone or whose work is in the project. The chats stay, to read.")
                }
            }
            if let said { Text(Redaction.text(said)).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true) }
        }
        .task { await look() }
    }

    private func note(_ words: String) -> some View { Text(words).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).padding(14) }

    /// What there is first; then, one after another, how big each is and what's in it.
    private func look() async {
        let found = await model.findCopies()
        copies = found.map { one in copies?.first { $0.id == one.id && $0.looked && $0.chat == one.chat } ?? one }
        for one in found where !Task.isCancelled {
            let looked = await model.looked(at: one)
            if let index = copies?.firstIndex(where: { $0.id == one.id }) { copies?[index] = looked }
        }
    }

    /// Nobody needs these: their work is in the project, or their chat is gone and left nothing.
    private var spent: [AppModel.FoundCopy] { (copies ?? []).filter { one in one.losses?.isEmpty == true && one.work == 0 && one.chat.map { chat in model.together.run(of: chat)?.isIn(chat) == true && !model.isBusy(chat) } ?? true } }

    private func clear() {
        let all = spent
        removing = nil
        Task {
            var gone = 0
            for one in all {
                busy = one.id
                let words = await model.remove(one)
                if FileManager.default.fileExists(atPath: one.copy.root) { said = "“\(one.title ?? one.copy.name)” is still there. \(words)" } else { gone += 1 }
            }
            busy = nil
            if gone == all.count { said = "Removed \(gone) copies." }
            await look()
        }
    }

    private func remove(_ found: AppModel.FoundCopy) {
        (removing, busy) = (nil, found.id)
        Task {
            said = await model.remove(found)
            busy = nil
            await look()
        }
    }
}

/// One copy: whose it was and in which project, where it is, its size, and what would go with it.
private struct CopyRow: View {
    @Environment(AppModel.self) private var model
    let found: AppModel.FoundCopy
    let isAsked: Bool
    let isBusy: Bool
    let ask: (Bool) -> Void
    let remove: () -> Void

    var body: some View {
        let project = (found.copy.project as NSString).lastPathComponent, loses = found.looked && found.losses?.isEmpty != true
        HStack(alignment: .top, spacing: 11) {
            Group { if let maker = found.maker { MakerBadge(maker: maker, size: 22) } else { Image(systemName: "arrow.triangle.branch").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).frame(width: 22, height: 22) } }.padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(Redaction.text(found.title ?? found.copy.name)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail)
                    Text("in \(project)").foregroundStyle(Theme.inkTertiary).lineLimit(1).fixedSize()
                }
                .font(.system(size: 13))
                Text(model.paths.displayPath(found.copy.root)).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Text(facts).font(.system(size: 12)).foregroundStyle(loses ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary)).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                if isAsked {
                    HStack(spacing: 8) {
                        Text(loses ? found.losses.map(ProjectCopy.after) ?? "What's in it may be gone for good." : "The chat stays, to read.").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).opacity(loses || found.chat != nil ? 1 : 0)
                        Button(loses ? "Remove it all the same" : "Remove it", role: .destructive, action: remove)
                        Button("Keep it") { ask(false) }
                    }
                    .buttonStyle(QuietButtonStyle(compact: true)).padding(.top, 4)
                }
            }
            Spacer(minLength: 8)
            if isBusy { Spinner(size: 11, quiet: true).padding(.top, 5) } else if !isAsked {
                HStack(spacing: 2) {
                    if let chat = found.chat { Button { model.settingsPart = nil; model.openInPlace(chat) } label: { Image(systemName: "text.bubble") }.help("Go to its chat").accessibilityLabel("Go to its chat") }
                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: found.copy.root)]) } label: { Image(systemName: "folder") }.help("Show it in Finder").accessibilityLabel("Show in Finder")
                    Button("Remove…") { ask(true) }.disabled(!found.looked).help("You see what would be lost first").accessibilityLabel("Remove the copy \(found.title ?? found.copy.name)")
                }
                .buttonStyle(PaneButtonStyle())
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .accessibilityElement(children: .contain)
    }

    /// "Nothing in Lanes shows it. 84 MB. Nothing would be lost."
    private var facts: String {
        let size = found.size.map { $0.formatted(.byteCount(style: .file)) }
        let kept = found.chat.flatMap { chat in model.together.run(of: chat).map { $0.isIn(chat) } } == true ? "Its work is in the project" : nil
        return [found.chat == nil ? "Its chat isn't in Lanes any more" : nil, kept, size, found.looked ? CopyWords.losing(found.losses, work: found.work, branch: found.copy.branch) : "Looking at what's in it…"].compactMap { $0 }.joined(separator: ". ") + (found.looked ? "." : "")
    }
}
