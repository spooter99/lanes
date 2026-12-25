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
        let recent = model.recentFolders(for: .claude, limit: 6)
        let place = start.folder ?? recent.first?.folder
        let account = start.accountId.flatMap(model.account) ?? recent.first { $0.folder == place }?.account ?? signedIn.first
        let sharing = place.map(model.liveConversations) ?? 0
        let canCopy = place.map(Worktree.isPossible) ?? false
        let written = !start.files.isEmpty || !start.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let usual = account.map(model.usualChoices) ?? UsualChoices()
        VStack(spacing: 0) {
            // The names as long as there's room for.
            ViewThatFits(in: .horizontal) {
                ForEach([24, 15, 9], id: \.self) { most in
                    HStack(spacing: 0) {
                        folderMenu(recent, place, most)
                        if canCopy { StartCopyMenu(copy: $start.copy, branch: branch, most: most) }
                        if let account { accountMenu(account, most) }
                        Spacer(minLength: 8)
                        Button("More options") { start.folder = place; start.accountId = account?.id; openOptions() }.buttonStyle(ComposerButtonStyle()).fixedSize()
                            .help("Name it, pick up an earlier conversation, or turn off Remote Control")
                    }
                }
            }
            .padding(.horizontal, 2).padding(.bottom, 4)
            WritingBox(text: $start.text, files: $start.files, placeholder: "What should Claude do?", folder: place,
                       configFolder: account?.folder.url(home: model.paths.home), commands: CommandHint.starters, minLines: 2, suggestionRows: 6,
                       focusRequests: focus, onMake: { start.field = $0 }, history: { [] },
                       onCommand: { start.text = $0.name; begin(place, account) }, onSend: { begin(place, account) }) {
                Button { begin(place, account) } label: { Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold)) }
                    .buttonStyle(SendButtonStyle(ready: written && place != nil && account != nil)).disabled(place == nil || account == nil)
                    .help(written ? "Start (Return). Shift-Return starts a new line." : "Open an empty conversation here")
                    .accessibilityLabel(written ? "Start" : "Open an empty conversation")
                    .animation(.easeOut(duration: 0.12), value: written)
            }
            HStack(spacing: 0) {
                AddMenu(files: $start.files, text: $start.text, folder: place, configFolder: account?.folder.url(home: model.paths.home)) { focus += 1 }
                StartModeMenu(mode: $start.choices.mode, usual: usual.mode)
                Spacer(minLength: 8)
                StartModelMenus(choices: $start.choices, usual: usual)
            }
            .padding(.horizontal, 2).padding(.top, 4)
            if sharing > 0, canCopy, start.copy == nil {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.caution)
                    Text(sharing == 1 ? "Another conversation is working in this folder. They can overwrite each other's changes."
                                      : "\(sharing) conversations are working in this folder. They can overwrite each other's changes.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button { start.copy = .fresh } label: { Text("Use its own copy").underline().foregroundStyle(Theme.ink) }.buttonStyle(.plain)
                }
                .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9).padding(.top, 10)
            }
            if recent.count > 1 {
                FlowRow(spacing: 8, centered: true) {
                    ForEach(recent, id: \.folder) { item in
                        Button { choose(item.folder, item.account); focus += 1 } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary)
                                Text(item.folder.folderName).truncationMode(.middle)
                            }
                        }
                        .buttonStyle(ChipStyle(selected: item.folder == place))
                        .help("\(model.paths.displayPath(item.folder)), \(model.displayName(item.account))")
                        .accessibilityAddTraits(item.folder == place ? .isSelected : [])
                    }
                }
                .padding(.top, 24)
            }
        }
        .onAppear { if !written { start.reset() } }
        .task(id: place) { branch = await Task.detached { place.flatMap(Worktree.branch) }.value }
        // A folder dropped anywhere on the page.
        .onChange(of: start.dropped) { _, url in
            guard let url else { return }
            start.dropped = nil
            choose(url, model.lastAccount(for: url).flatMap(model.account))
            focus += 1
        }
    }

    // MARK: The row under the box

    private func folderMenu(_ recent: [(folder: URL, account: Account)], _ place: URL?, _ most: Int) -> some View {
        Menu {
            ForEach(recent, id: \.folder) { item in
                Toggle(isOn: Binding(get: { item.folder == place }, set: { _ in choose(item.folder, item.account) })) {
                    Text(item.folder.folderName)
                    Text(model.paths.displayPath(item.folder))
                }
            }
            Divider()
            Button("Another folder…", action: chooseFolder)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "folder").font(.system(size: 11.5))
                Text(place.map { StartCopyMenu.short($0.folderName, most) } ?? "Choose a folder").lineLimit(1)
            }
        }
        .modifier(QuietMenu())
        .help(place.map { "Claude works in \(model.paths.displayPath($0))" } ?? "Where Claude works")
        .accessibilityLabel("Folder: \(place?.folderName ?? "none")")
    }

    private func accountMenu(_ account: Account, _ most: Int) -> some View {
        Menu {
            ForEach(signedIn) { other in
                Toggle(isOn: Binding(get: { other.id == account.id }, set: { _ in start.accountId = other.id; start.accountByHand = true })) { Text(model.displayName(other)) }
            }
        } label: {
            HStack(spacing: 6) {
                AccountDot(color: account.color, size: 7)
                Text(StartCopyMenu.short(model.displayName(account), most)).lineLimit(1)
            }
        }
        .modifier(QuietMenu()).help("The account it uses: \(model.displayName(account))").accessibilityLabel("Account: \(model.displayName(account))")
    }

    private var signedIn: [Account] { model.accounts.filter { model.status($0.id).auth?.loggedIn == true } }

    // MARK: Actions

    private func choose(_ url: URL, _ usual: Account?) {
        start.folder = model.asListed(url)
        if !start.accountByHand { start.accountId = usual?.id }
        if !Worktree.isPossible(in: url) { start.copy = nil }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "Choose the folder Claude works in"
        if panel.runModal() == .OK, let url = panel.url { choose(url, model.lastAccount(for: url).flatMap(model.account)); focus += 1 }
    }

    private func begin(_ folder: URL?, _ account: Account?) {
        guard let folder, let account else { return }
        let message = MessageFiles.join(start.text.trimmingCharacters(in: .whitespacesAndNewlines), files: MessageFiles.paths(start.files))
        guard model.startSession(accountId: account.id, folder: folder, message: message, ownCopy: start.copy != nil,
                                 copyFrom: start.copy, choices: start.choices) != nil else { return }
        start.text = ""
        start.files = []
        start.reset()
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
    var accountId: UUID?
    /// Picked by the person, so another folder doesn't bring its usual account along.
    var accountByHand = false
    var choices = StartChoices()
    /// Works in a copy of its own, made from this.
    var copy: Worktree.Base?
    /// A folder let go over the page.
    var dropped: URL?
    @ObservationIgnored weak var field: NSTextView?

    /// Back to the usual, once it has started or when nothing was written.
    func reset() {
        (folder, accountId, accountByHand, choices, copy) = (nil, nil, false, StartChoices(), nil)
    }
}
