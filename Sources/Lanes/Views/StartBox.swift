import SwiftUI
import AppKit
import LanesCore

/// Starting with a sentence: where and for whom above the box, the message, and under it how Claude
/// works, in the same places as in a conversation. The folders used lately are one click away.
struct StartBox: View {
    @Environment(AppModel.self) private var model
    let openOptions: () -> Void
    @State private var start = StartDraft.shared
    @State private var focus = 0
    /// The branch the folder is on now.
    @State private var branch: String?

    var body: some View {
        let recent = model.startFolders(limit: 6)
        let place = start.folder ?? recent.first
        let picks = start.agents(in: place, model)
        let claude = picks.first { $0.maker == .claude }, account = claude?.account.flatMap(model.account)
        let several = start.isSeveral, sharing = place.map(model.liveConversations) ?? 0
        let canCopy = place.map(Worktree.isPossible) ?? false
        let written = !start.files.isEmpty || !start.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let ready = place != nil && picks.allSatisfy { $0.maker != .claude || $0.account != nil } && model.together.preparing == nil && (!several || written && picks.count > 1)
        VStack(spacing: 0) {
            // The names as long as there's room for.
            ViewThatFits(in: .horizontal) {
                ForEach([24, 15, 9], id: \.self) { most in
                    HStack(spacing: 0) {
                        folderMenu(recent, place, most)
                        if several { SeveralPlaceMenu(start: start, canCopy: canCopy, branch: branch) } else if canCopy { StartCopyMenu(copy: $start.copy, branch: branch, most: most) }
                        if let account { accountMenu(account, picks, most) }
                        Spacer(minLength: 8)
                        Button("More options") { start.folder = place; openOptions() }.buttonStyle(ComposerButtonStyle()).fixedSize()
                            .help("Name it, pick up an earlier conversation, or turn off Remote Control")
                    }
                }
            }
            .padding(.horizontal, 2).padding(.bottom, 4)
            WritingBox(text: $start.text, files: $start.files, placeholder: several ? "What should they do?" : "What should \(picks[0].maker.name) do?", folder: place,
                       configFolder: account?.folder.url(home: model.paths.home), commands: model.startCommands(picks), minLines: 2, suggestionRows: 6,
                       focusRequests: focus, onMake: { start.field = $0 }, history: { [] },
                       onCommand: { start.text = $0.name; begin(place, picks, canCopy) }, onSend: { begin(place, picks, canCopy) }) {
                Button { begin(place, picks, canCopy) } label: { Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold)) }
                    .buttonStyle(SendButtonStyle(ready: written && ready)).disabled(!ready)
                    .help(several ? "Give it to all of them (Return)" : written ? "Start (Return). Shift-Return starts a new line." : "Open an empty conversation here")
                    .accessibilityLabel(written ? "Start" : "Open an empty conversation")
                    .animation(.easeOut(duration: 0.12), value: written)
            }
            HStack(spacing: 0) {
                AddMenu(files: $start.files, text: $start.text, folder: place, configFolder: account?.folder.url(home: model.paths.home)) { focus += 1 }
                if !several, let pick = picks.first { StartAgentMode(pick: pick) { start.pick($0, at: 0, from: picks) } }
                Spacer(minLength: 8)
                StartAgents(start: start, picks: picks, folder: place, canCopy: canCopy)
            }
            .padding(.horizontal, 2).padding(.top, 4)
            if let preparing = model.together.preparing {
                GettingReady(preparing: preparing).transition(.opacity)
            } else if several, !canCopy, let place {
                if start.onlyAnswers { caution("They look around \(place.folderName) and answer. Nothing is changed.", isQuiet: true, action: nil) {} } else {
                    caution("\(place.folderName) isn't a git project, so they'd all work in the same folder and can overwrite each other's changes.", action: "Let them only answer") { start.onlyAnswers = true }
                }
            } else if !several, sharing > 0, canCopy, start.copy == nil {
                caution(sharing == 1 ? "Another conversation is open in this folder. They can overwrite each other's changes."
                                     : "\(sharing) conversations are open in this folder. They can overwrite each other's changes.", action: "Give this one its own copy") { start.copy = .fresh }
            }
            if recent.count > 1 {
                FlowRow(spacing: 8, centered: true) {
                    ForEach(recent, id: \.self) { folder in
                        Button { choose(folder); focus += 1 } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary)
                                Text(folder.folderName).truncationMode(.middle)
                            }
                        }
                        .buttonStyle(ChipStyle(selected: folder == place))
                        .help(model.paths.displayPath(folder))
                        .accessibilityAddTraits(folder == place ? .isSelected : [])
                    }
                }
                .padding(.top, 24)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.together.preparing == nil)
        .onAppear { if !written, model.together.preparing == nil { start.reset() } }
        .task(id: place) { branch = await Task.detached { place.flatMap(Worktree.branch) }.value }
        // A folder dropped anywhere on the page.
        .onChange(of: start.dropped) { _, url in
            guard let url else { return }
            start.dropped = nil
            choose(url)
            focus += 1
        }
    }

    /// What to know before starting, and what to do about it.
    private func caution(_ words: String, isQuiet: Bool = false, action: String?, act: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: isQuiet ? "text.bubble" : "exclamationmark.triangle").foregroundStyle(isQuiet ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.caution))
            Text(words).fixedSize(horizontal: false, vertical: true)
            if let action { Button(action: act) { Text(action).underline().foregroundStyle(Theme.ink) }.buttonStyle(.plain).fixedSize() }
        }
        .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9).padding(.top, 10)
    }

    // MARK: The row under the box

    private func folderMenu(_ recent: [URL], _ place: URL?, _ most: Int) -> some View {
        Menu {
            ForEach(recent, id: \.self) { folder in
                Toggle(isOn: Binding(get: { folder == place }, set: { _ in choose(folder) })) {
                    Text(folder.folderName)
                    Text(model.paths.displayPath(folder))
                }
            }
            Divider()
            Button("Another folder…", action: chooseFolder)
            if let place { Button("Make a project from \(place.folderName)…") { model.makeProject(from: place) } }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "folder").font(.system(size: 11.5))
                Text(place.map { StartCopyMenu.short($0.folderName, most) } ?? "Choose a folder").lineLimit(1)
            }
        }
        .modifier(QuietMenu())
        .help(place.map { "The work happens in \(model.paths.displayPath($0))" } ?? "Where the work happens")
        .accessibilityLabel("Folder: \(place?.folderName ?? "none")")
    }

    private func accountMenu(_ account: Account, _ picks: [AgentPick], _ most: Int) -> some View {
        Menu {
            ForEach(model.signedInAccounts) { other in
                Toggle(isOn: Binding(get: { other.id == account.id }, set: { _ in start.use(other.id, picks) })) { Text(model.displayName(other)) }
            }
        } label: {
            HStack(spacing: 6) {
                AccountDot(color: account.color, size: 7)
                Text(StartCopyMenu.short(model.displayName(account), most)).lineLimit(1)
            }
        }
        .modifier(QuietMenu()).help("The account Claude uses: \(model.displayName(account))").accessibilityLabel("Account: \(model.displayName(account))")
    }

    // MARK: Actions

    private func choose(_ url: URL) {
        start.folder = model.asListed(url)
        if !Worktree.isPossible(in: url) { start.copy = nil }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "Choose the folder to work in"
        if panel.runModal() == .OK, let url = panel.url { choose(url); focus += 1 }
    }

    private func begin(_ folder: URL?, _ picks: [AgentPick], _ canCopy: Bool) {
        guard let folder, model.together.preparing == nil else { return }
        model.start(start.order(in: folder, picks, canCopy: canCopy)) { went in if went { start.sent() } }
    }
}

/// What's written and picked for a session that hasn't started. It waits here while you look at something
/// else or open More options, and `DraftKeeper` keeps the words and the files between launches.
@MainActor
@Observable
final class StartDraft {
    static let shared = StartDraft()
    var text = "" { didSet { if text != oldValue { changed?() } } }
    var files: [URL] = [] { didSet { if files != oldValue { changed?() } } }
    @ObservationIgnored var changed: (() -> Void)?
    var folder: URL?
    /// Who does it, once the person has said: another folder doesn't change it then. Empty: who's usual there.
    var picks: [AgentPick] = []
    /// The task goes to all of them at once.
    var isSeveral = false
    /// Several without a copy of their own: they answer, and change nothing.
    var onlyAnswers = false
    /// The list of agents and models is asked for from elsewhere (pictures).
    var choosing = false
    /// Works in a copy of its own, made from this.
    var copy: Worktree.Base?
    /// A folder let go over the page.
    var dropped: URL?
    @ObservationIgnored weak var field: NSTextView?

    /// Another maker's agent does it.
    func begin(with maker: Maker) { (picks, isSeveral) = ([AgentPick(maker: maker)], false) }

    /// Back to the usual, once it has started or when nothing was written.
    func reset() {
        (folder, picks, isSeveral, onlyAnswers, copy) = (nil, [], false, false, nil)
    }

    /// It's on its way: the box is empty for the next one.
    func sent() {
        text = ""
        files = []
        reset()
    }

    func agents(in folder: URL?, _ model: AppModel) -> [AgentPick] { picks.isEmpty ? [model.usualPick(in: folder)] : picks }

    /// Claude works for this account.
    func use(_ account: UUID, _ shown: [AgentPick]) {
        picks = shown.map { pick in
            guard pick.maker == .claude else { return pick }
            var pick = pick
            pick.account = account
            return pick
        }
    }

    func order(in folder: URL, _ picks: [AgentPick], canCopy: Bool, name: String? = nil, remoteControl: Bool? = nil) -> StartOrder {
        let several = isSeveral && picks.count > 1
        return StartOrder(folder: folder, picks: several ? picks : Array(picks.prefix(1)), text: text, files: files, copy: !canCopy || several && onlyAnswers ? nil : copy ?? (several ? .head : nil),
                          onlyAnswers: several && onlyAnswers, name: name, remoteControl: remoteControl)
    }
}
