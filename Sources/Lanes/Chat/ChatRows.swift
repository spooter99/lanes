import SwiftUI
import AppKit
import LanesCore

/// One entry of the chat, with the space above it and, at the end of Claude's turn, what to do with the answer.
struct EntryRow: View, Equatable {
    let row: ChatRow
    let chat: ChatStore
    /// The session's folder: files are named from it.
    let folder: String?
    /// The conversation's last entry: its answer keeps its actions in view.
    let newest: Bool
    /// How much of Claude's work shows.
    let detail: Preferences.ChatDetail
    /// In a helper's own conversation: nothing in it is the person's to change.
    var isHelpers = false
    @State private var hovering = false

    nonisolated static func == (a: EntryRow, b: EntryRow) -> Bool { a.newest == b.newest && a.detail == b.detail && a.folder == b.folder && a.row == b.row }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            entry
            if let end = row.end {
                TurnFoot(end: end, chat: chat, newest: newest).opacity(newest || hovering ? 1 : 0)
            }
        }
        .contentShape(Rectangle())
        .onHover { if row.end != nil || row.entry.isMessage { hovering = $0 } }
        .padding(.top, space)
    }

    /// Steps and words sit close together; a new message from the person starts a new part. What can
    /// be done with a message or an answer stands in the space after it.
    private var space: CGFloat {
        switch row.gap {
        case .first: 0
        case .within: 10
        case .afterPerson: 4
        case .afterCommand: 16
        case .afterNews: 5
        case .turn: 14
        }
    }

    @ViewBuilder private var entry: some View {
        switch row.entry {
        case .steps(let id, let items): StepsRow(id: id, items: items, chat: chat, folder: folder, detail: detail)
        case .artifact(_, let link): ArtifactCard(link: link, chat: chat)
        case .message(let item):
            switch item.body {
            case .user(let text, let images):
                VStack(alignment: .trailing, spacing: 2) {
                    UserBubble(id: item.id, text: text, images: images, date: item.date, chat: chat)
                        .contextMenu { if !isHelpers { MessageMenu(id: item.id, text: text, images: images, chat: chat) } }
                    // Its room is always there, so nothing moves as the pointer passes.
                    ZStack(alignment: .trailing) {
                        Color.clear.frame(height: MessageFoot.height)
                        if hovering, !isHelpers { MessageFoot(id: item.id, text: text, images: images, date: item.date, chat: chat) }
                    }
                }
            case .text(let text):
                MarkdownView(text: text).equatable()
                    .environment(\.reply, Reply(id: item.id, text: text))
                    .contextMenu { replyActions(item.id, text) }
            case .command(let name, let output): CommandRow(name: name, output: output)
            case .note(let note): NoteRow(note: note, maker: item.maker ?? .claude, again: newest && !isHelpers ? chat : nil)
            case .tool(let call) where call.kind == .question: QuestionRow(call: call, chat: chat)
            case .tool(let call) where call.kind == .sent: SentFiles(call: call, chat: chat)
            case .tool(let call) where call.startsChats: StartedChats(call: call, chat: chat)
            case .tool(let call): PlanRow(call: call, id: item.id, chat: chat)
            case .thinking: EmptyView()
            }
        }
    }

    @ViewBuilder private func replyActions(_ id: String, _ text: String) -> some View {
        Button("Copy Reply as Markdown") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
        Button("Read Beside the Chat") { chat.panel = .reading(id: id, text) }
    }
}

enum SecondOpinion {
    static let title = "Second opinion"
    static let words = "What do you think of the last answer there? Say what's right, what's wrong or missing, and what you'd do differently. Look at the files yourself, and don't change any."
}

/// Under a finished answer: copy it, read it large, and when it came.
private struct TurnFoot: View {
    @Environment(AppModel.self) private var model
    let end: ChatRow.TurnEnd
    let chat: ChatStore
    /// The end of the conversation: a copy of it goes on from here.
    let newest: Bool

    var body: some View {
        HStack(spacing: 2) {
            CopyIcon(text: end.text, what: "Copy this reply, as Markdown")
            Button { chat.panel = .reading(id: end.textId, end.text) } label: { Image(systemName: "book") }
                .buttonStyle(RowIconStyle()).help("Read it large, beside the chat").accessibilityLabel("Read beside the chat")
            let record = model.record(chat.id), helpers = model.helpers(for: chat.id)
            if let origin = record?.beside.flatMap(model.record) {
                Button { model.giveBack(end.text, from: chat.id) } label: { Image(systemName: "arrowshape.turn.up.left") }
                    .buttonStyle(RowIconStyle()).help("Put this in the box of “\(model.title(of: origin.id))”, for \(origin.maker.name)").accessibilityLabel("Give it to \(origin.maker.name)")
            } else if newest, !helpers.isEmpty {
                Menu {
                    Section("A second opinion") {
                        ForEach(helpers) { helper in Button { model.askBeside(helper, SecondOpinion.words, from: chat.id, name: SecondOpinion.title) } label: { Text("Ask \(helper.name)"); Text("What was said here goes to \(helper.company)") } }
                    }
                } label: { Image(systemName: "person.2") }
                    .menuStyle(.button).buttonStyle(RowIconStyle()).menuIndicator(.hidden).fixedSize()
                    .help("Ask another agent what it thinks of this, beside the chat").accessibilityLabel("A second opinion")
            }
            if newest, record?.isShared != true {
                Button { model.branchOff(chat.id) } label: { Image(systemName: "arrow.triangle.branch") }
                    .buttonStyle(RowIconStyle()).help("Branch off: carry on in a copy of this conversation. This one stays as it is.").accessibilityLabel("Branch off")
            }
            Text(Self.when(end)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Theme.inkTertiary).padding(.leading, 6)
                .help(end.date.map { ConversationDate.full(for: $0) } ?? "")
        }
        .padding(.leading, -6)
        .frame(maxWidth: .infinity, minHeight: 22, maxHeight: 22, alignment: .leading)
        .padding(.top, 6)
        .environment(\.layoutDirection, TextDirection.isRightToLeft(end.text) ? .rightToLeft : .leftToRight)
    }

    private static func when(_ end: ChatRow.TurnEnd) -> String {
        [end.date.map { ConversationDate.label(for: $0) }, end.seconds.map { ShortDuration.words($0) }].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: The person

/// The person's message, on the right, with what they added to it above.
struct UserBubble: View {
    var id = ""
    let text: String
    let images: [Data]
    let date: Date?
    var waiting = false
    let chat: ChatStore
    @State private var whole = false
    @Environment(\.chatTextSize) private var size
    private static let most = 14

    var body: some View {
        let sent = AttachedFiles(text)
        let long = !whole && Self.isLong(sent.words)
        VStack(alignment: .trailing, spacing: 6) {
            if !images.isEmpty || !sent.files.isEmpty { attachments(sent.files) }
            if sent.isLeads { Text("From the project's agent").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).padding(.trailing, 2) }
            if !sent.words.isEmpty {
                let rtl = TextDirection.isRightToLeft(sent.words)
                TrailingShare(share: 0.8) {
                    VStack(alignment: .leading, spacing: 8) {
                        (LineComment.isMessage(sent.words) ? Self.comments(Redaction.text(sent.words), size) : Text(Redaction.text(sent.words)))
                            .font(.system(size: rtl ? size + 1 : size)).lineSpacing(rtl ? 6 : 4)
                            .foregroundStyle(Theme.ink).multilineTextAlignment(.leading).textSelection(.enabled)
                            .lineLimit(long ? Self.most : nil)
                            .accessibilityLabel("\(sent.isLeads ? "The project's agent" : "You") said: \(Redaction.text(sent.words))")
                        if Self.isLong(sent.words) {
                            Button(whole ? "Show less" : "Show all") { whole.toggle() }.buttonStyle(QuietLinkStyle())
                        }
                    }
                    .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .modifier(BubbleFill())
                    .help(date.map { ConversationDate.full(for: $0) } ?? "")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .opacity(waiting ? 0.6 : 1)
        .accessibilityHint(waiting ? "Sending" : "")
    }

    /// Comments on changed lines: the lines themselves as code, and quieter than what's said about them.
    private static func comments(_ text: String, _ size: CGFloat) -> Text {
        text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().reduce(Text("")) { out, line in
            let words = line.element.drop { $0 == " " }, end = line.offset == 0 ? "" : "\n"
            guard words.hasPrefix("> ") else { return out + Text(end + words) }
            return out + Text(end + words.dropFirst(2)).font(.system(size: size - 2, design: .monospaced)).foregroundStyle(Theme.inkSecondary)
        }
    }

    /// Something pasted in, more than people write.
    private static func isLong(_ text: String) -> Bool {
        text.utf16.count > 1_600 || text.utf8.lazy.filter { $0 == 0x0A }.count > most + 4
    }

    private func attachments(_ files: [String]) -> some View {
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(images.indices, id: \.self) { index in
                PictureTile(source: .data(images[index], key: "\(id)-\(index)")) {
                    if let file = MessagePicture.file(images[index], name: "\(id)-\(index)") { chat.panel = .file(ArtifactLink(title: "Picture", path: file.path)) }
                }
            }
            ForEach(files, id: \.self) { path in
                let link = ArtifactLink(title: (path as NSString).lastPathComponent, path: path)
                if FileKind(link) == .picture {
                    PictureTile(source: .file(path)) { chat.panel = .file(link) }
                } else {
                    Button { chat.panel = .file(link) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: FileKind(link) == .document ? "doc.text" : FileKind(link).symbol).font(.system(size: 11)).foregroundStyle(Theme.inkTertiary)
                            Text(Redaction.text(link.title)).font(.system(size: 12.5)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                        }
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(path)
                }
            }
        }
    }
}

/// Keeps its content to a share of the width, on the right.
private struct TrailingShare: Layout {
    let share: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        let size = subviews.first?.sizeThatFits(.init(width: width * share, height: nil)) ?? .zero
        return CGSize(width: size.width, height: size.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing, proposal: .init(width: bounds.width, height: bounds.height))
    }
}

/// A picture in a message. A click opens it beside the chat.
private struct PictureTile: View {
    let source: Pictures.Source
    let open: () -> Void
    @State private var picture: NSImage?

    var body: some View {
        Button(action: open) {
            ZStack {
                Rectangle().fill(Theme.bubble)
                if let picture { Image(nsImage: picture).resizable().scaledToFill() }
            }
            .frame(width: 128, height: 92)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Picture").help("Open the picture beside the chat")
        .task(id: source.key) { picture = await Pictures.small(source, width: 128, height: 92) }
    }
}

/// A slash command and what it said.
private struct CommandRow: View {
    let name: String
    let output: String
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(Redaction.text(name)).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(Theme.ink).lineLimit(3)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Theme.bubble, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if !output.isEmpty {
                Text(Redaction.text(output)).font(.system(size: 12)).lineSpacing(3).foregroundStyle(Theme.inkTertiary).lineLimit(6)
                    .multilineTextAlignment(.trailing).textSelection(.enabled).help(output.count > 200 ? String(output.prefix(2_000)) : "").padding(.trailing, 2)
            }
        }
        .padding(.leading, 80)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// A few ticks at the top left of a long conversation, one for each of the person's messages. A
/// click lists them, and choosing one goes there.
struct MessageTicks: View {
    let chat: ChatStore
    let count: Int
    @State private var listing = false
    @State private var hovering = false

    var body: some View {
        Button { listing = true } label: {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(0..<min(count, 6), id: \.self) { index in
                    Capsule().frame(width: index == min(count, 6) - 1 ? 14 : 9, height: 2)
                }
            }
            .foregroundStyle(hovering || listing ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.inkTertiary.opacity(0.7)))
            .padding(8)
            .background(hovering || listing ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help("Your messages").accessibilityLabel("Go to one of your messages")
        .popover(isPresented: $listing, arrowEdge: .trailing) {
            MessageList(messages: Self.messages(chat.entries)) { id in listing = false; chat.goTo = id }
        }
    }

    private static func messages(_ entries: [ChatEntry]) -> [MessageList.Message] {
        entries.compactMap { entry in
            guard case .message(let item) = entry, case .user(let text, let images) = item.body else { return nil }
            let sent = AttachedFiles(text)
            let words = sent.words.split(whereSeparator: \.isNewline).first.map(String.init) ?? (images.isEmpty && sent.files.isEmpty ? "" : "Picture or file")
            return .init(id: item.id, words: String(words.prefix(160)), when: item.date.map { ConversationDate.label(for: $0) } ?? "")
        }
    }
}

private struct MessageList: View {
    struct Message: Identifiable { let id: String, words: String, when: String }
    let messages: [Message]
    let choose: (String) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(messages) { message in Row(message: message) { choose(message.id) } }
            }
            .padding(6)
        }
        .defaultScrollAnchor(.bottom)
        .frame(width: 340, height: min(380, CGFloat(messages.count) * 28 + 12))
    }

    private struct Row: View {
        let message: Message
        let choose: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: choose) {
                HStack(spacing: 12) {
                    Text(Redaction.text(message.words)).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(message.when).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Theme.inkTertiary).lineLimit(1).fixedSize()
                }
                .padding(.horizontal, 10).frame(height: 28)
                .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
        }
    }
}

// MARK: Steps

/// What Claude did between two messages, a row each. A long run keeps its last few in view.
private struct StepsRow: View {
    let id: String
    let items: [ChatItem]
    let chat: ChatStore
    let folder: String?
    let detail: Preferences.ChatDetail

    var body: some View {
        let steps = ChatEntry.shownSteps(items, detail)
        let earlier = ChatEntry.earlierSteps(steps.count, detail)
        let unfolded = chat.openSteps.contains(id)
        VStack(alignment: .leading, spacing: 0) {
            if earlier > 0 {
                let summary = ChatEntry.summary(Array(steps.prefix(earlier)))
                if detail == .summary {
                    EarlierSteps(words: summary, changes: Self.changes(steps), pictures: unfolded ? [] : Self.pictures(steps), open: unfolded, help: unfolded ? "Hide the steps" : "Show the steps", chat: chat) { chat.toggleStep(id) }
                } else {
                    EarlierSteps(words: unfolded ? "Hide \(earlier) earlier steps" : "\(earlier) earlier steps", pictures: unfolded ? [] : Self.pictures(steps.prefix(earlier)), open: unfolded, help: summary, chat: chat) { chat.toggleStep(id) }
                }
            }
            ForEach(StepRun.together(unfolded ? steps[...] : steps[earlier...]), id: \.first!.id) { run in
                if run.count > 1 {
                    let id = "run-" + run[0].id, open = chat.isOpen(id, detail)
                    EarlierSteps(words: ChatEntry.summary(run), pictures: open ? [] : Self.pictures(run), quiet: false, open: open, help: open ? "Hide the steps" : "Show the steps", chat: chat) { chat.toggleStep(id) }
                    if open { VStack(alignment: .leading, spacing: 0) { ForEach(run) { step($0) } }.padding(.leading, 14) }
                } else { step(run[0]) }
            }
        }
        // The rows' own air: the first line of text above and below sits as close as the next step would.
        .padding(.vertical, -2)
    }

    @ViewBuilder private func step(_ item: ChatItem) -> some View {
        switch item.body {
        case .tool(let call) where call.kind == .helper: AgentStep(call: call, chat: chat).padding(.vertical, 2)
        case .tool(let call) where call.kind == .workflow: WorkflowCard(call: call, chat: chat).padding(.vertical, 2)
        case .tool(let call): StepRow(id: item.id, call: call, open: chat.isOpen(item.id, detail), folder: folder, chat: chat).equatable()
        case .thinking(let seconds):
            Text("Thought for \(ShortDuration.words(seconds ?? 0))").font(.system(size: 13)).foregroundStyle(Theme.inkTertiary).frame(height: StepRow.height)
        default: EmptyView()
        }
    }

    private static func pictures(_ steps: some Sequence<ChatItem>) -> [ToolCall] {
        steps.compactMap { if case .tool(let call) = $0.body, call.picture != nil { return call } else { return nil } }
    }

    private static func changes(_ steps: [ChatItem]) -> (added: Int, removed: Int) {
        steps.reduce(into: (0, 0)) { sum, item in
            guard case .tool(let call) = item.body, call.state != .failed, let change = call.change else { return }
            sum.added += change.added
            sum.removed += change.removed
        }
    }
}

/// A run of steps behind one line.
private struct EarlierSteps: View {
    let words: String
    var changes: (added: Int, removed: Int) = (0, 0)
    var pictures: [ToolCall] = []
    /// Fainter than a step itself.
    var quiet = true
    let open: Bool
    let help: String
    let chat: ChatStore
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Button { withAnimation(.easeOut(duration: 0.15)) { toggle() } } label: {
                HStack(spacing: 7) {
                    Text(Redaction.text(words)).lineLimit(1).truncationMode(.tail)
                    if changes.added + changes.removed > 0 { LineCounts(added: changes.added, removed: changes.removed) }
                    StepChevron(open: open)
                }
                .font(.system(size: 13)).foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : quiet ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.inkSecondary))
                .frame(height: StepRow.height).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }.help(help)
            if !pictures.isEmpty { Spacer(minLength: 0); SeenThumbs(calls: pictures, chat: chat) }
        }
    }
}

struct StepChevron: View {
    let open: Bool
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Theme.inkTertiary)
            .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
    }
}

/// One step: "**Edit** ⟦src/cart.ts⟧ +28 −9 ›". A click opens what it did, under it.
private struct StepRow: View, Equatable {
    let id: String
    let call: ToolCall
    let open: Bool
    let folder: String?
    let chat: ChatStore
    @State private var hovering = false
    static let height: CGFloat = 26

    nonisolated static func == (a: StepRow, b: StepRow) -> Bool { a.open == b.open && a.id == b.id && a.folder == b.folder && a.call == b.call }

    var body: some View {
        // While it's under way it says so: "Editing cart.ts".
        let line = call.state == .running && call.change == nil ? call.lineUnderWay : call.line(in: folder)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button { withAnimation(.easeOut(duration: 0.15)) { chat.toggleStep(id) } } label: { label(line) }
                    .buttonStyle(.plain).onHover { hovering = $0 }
                    .accessibilityLabel([line.verb, line.chip ?? "", line.words, call.state == .failed ? "failed" : call.state == .running ? "under way" : ""]
                        .filter { !$0.isEmpty }.joined(separator: " "))
                    .accessibilityHint(open ? "Hides what it did" : "Shows what it did")
                    .contextMenu { actions }
                if !open, call.picture != nil {
                    Spacer(minLength: 0)
                    SeenThumbs(calls: [call], chat: chat)
                } else if open, let path = call.path {
                    Spacer(minLength: 0)
                    Button("Open file") { chat.panel = .file(ArtifactLink(title: (path as NSString).lastPathComponent, path: path)) }
                        .buttonStyle(QuietLinkStyle()).fixedSize().help("Open \((path as NSString).lastPathComponent) beside the chat")
                } else if open, let beside {
                    Spacer(minLength: 0)
                    Button(call.kind == .command ? "Follow its output" : "See its steps") { chat.panel = beside }
                        .buttonStyle(QuietLinkStyle()).fixedSize().help("Open it beside the chat")
                }
            }
            if open, hasMore { StepDetail(call: call, folder: folder, chat: chat).padding(.top, 3).padding(.bottom, 9) }
        }
    }

    /// "Finished a to-do" says it all.
    private var hasMore: Bool { !call.isQuiet || !call.detail.isEmpty }

    /// What went on beside the conversation: a task, or a helper's own conversation.
    private var beside: PanelContent? {
        if let task = call.task { return .task(id: task, title: call.words.isEmpty ? call.title : call.words) }
        guard let helper = call.helper, let file = chat.helperFile(helper), FileManager.default.fileExists(atPath: file) else { return nil }
        return .helper(file: file, title: call.words.isEmpty ? call.title : call.words)
    }

    private func label(_ line: StepLine) -> some View {
        // What Claude changed stands out; what it only looked at stays quiet.
        let changes = [.edit, .write].contains(call.kind)
        return HStack(spacing: 8) {
            if !line.verb.isEmpty {
                Text(line.verb).font(.system(size: 13, weight: changes ? .semibold : .regular))
                    .foregroundStyle(changes || hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary)).fixedSize()
            }
            if let chip = line.chip {
                Text(Redaction.text(chip)).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(call.path != nil ? .head : .tail)
                    .foregroundStyle(changes || hovering ? AnyShapeStyle(Theme.ink.opacity(0.92)) : AnyShapeStyle(Theme.inkSecondary))
                    .padding(.horizontal, 6).frame(height: 20)
                    .background(Theme.bubble, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            if !line.words.isEmpty {
                Text(Redaction.text(line.words)).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
            }
            if let change = call.change, call.state != .failed { LineCounts(added: change.added, removed: change.removed) }
            if let task = call.task { InBackground(id: task, chat: chat) }
            else if call.state == .running { StepClock(call: call, chat: chat) }
            if call.state == .failed {
                Text(call.wasRefused ? "Not allowed" : "Failed").font(.system(size: 12)).foregroundStyle(call.wasRefused ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.danger)).fixedSize()
            }
            if hasMore { StepChevron(open: open) }
        }
        .frame(height: Self.height).contentShape(Rectangle())
        .help(call.path ?? (call.kind == .command ? String(call.detail.prefix(600)) : ""))
    }

    @ViewBuilder private var actions: some View {
        if let path = call.path {
            Button("Open Beside the Chat") { chat.panel = .file(ArtifactLink(title: (path as NSString).lastPathComponent, path: path)) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            Button("Copy Path") { copy(path) }
        } else if call.kind == .command {
            Button("Copy Command") { copy(call.detail) }
        }
        if !call.output.isEmpty { Button("Copy Output") { copy(call.output) } }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// What a step did: the lines it changed, or what it ran and what came back.
private struct StepDetail: View {
    let call: ToolCall
    let folder: String?
    let chat: ChatStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let change = call.change, call.state != .failed {
                DiffView(change: change, limit: 18)
            } else if call.picture != nil {
                SeenPictureTile(call: call, most: CGSize(width: 340, height: 230), chat: chat)
            } else if let path = call.path, call.kind == .read, FileKind(ArtifactLink(title: "", path: path)) == .picture {
                PictureTile(source: .file(path)) { chat.panel = .file(ArtifactLink(title: (path as NSString).lastPathComponent, path: path)) }
            } else if call.kind == .helper || call.kind == .todos {
                // A helper's brief, then its answer; or the to-do list.
                let answer = call.kind == .helper ? Self.shown(call.output) : ""
                VStack(alignment: .leading, spacing: 0) {
                    if !call.detail.isEmpty { MarkdownView(text: call.detail, size: 13).equatable().padding(.horizontal, 14).padding(.vertical, 11) }
                    if !call.detail.isEmpty, !answer.isEmpty { Rectangle().fill(Theme.line.opacity(0.7)).frame(height: 1) }
                    if !answer.isEmpty { MarkdownView(text: answer, size: 13).equatable().padding(.horizontal, 14).padding(.vertical, 11) }
                }
                .background(well)
            } else if ![.edit, .write].contains(call.kind) || call.state == .failed {
                output
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var well: some View { RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).fill(Theme.well) }

    /// The command, then what it said, in one box.
    @ViewBuilder private var output: some View {
        let asked = call.path != nil ? "" : call.kind == .search ? searched : String(call.detail.prefix(4_000))
        let answer = Self.shown(call.output)
        if !asked.isEmpty || !answer.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if !asked.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        if call.kind == .command { Text("$").foregroundStyle(Theme.inkTertiary) }
                        Text(Redaction.text(asked)).foregroundStyle(Theme.ink.opacity(0.92)).textSelection(.enabled)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 11)
                }
                if !asked.isEmpty, !answer.isEmpty { Rectangle().fill(Theme.line.opacity(0.7)).frame(height: 1) }
                if !answer.isEmpty {
                    let words = Text(Redaction.text(answer)).foregroundStyle(Theme.inkSecondary).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 11)
                    // Short output is only text; long output scrolls in its own box.
                    if answer.utf8.lazy.filter({ $0 == 0x0A }).count < 14, answer.utf16.count < 1_200 { words } else { ScrollView { words }.frame(height: 260) }
                }
            }
            .font(.system(size: 12, design: .monospaced)).lineSpacing(3.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(well)
            .environment(\.layoutDirection, .leftToRight)
        } else if call.state == .running {
            Text("Nothing back yet").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
        } else if call.path == nil {
            Text("It said nothing back").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
        }
    }

    /// Where it looked, when that wasn't the whole project.
    private var searched: String {
        guard !call.detail.isEmpty else { return "" }
        let place = ShortPath.short(call.detail, in: folder)
        return folder.map { place == ($0 as NSString).lastPathComponent } == true ? "" : "in " + place
    }

    private static func shown(_ output: String) -> String {
        String(output.prefix(12_000)).trimmingCharacters(in: .newlines)
    }
}

extension ChatStore {
    func toggleStep(_ id: String) {
        staysPutUntil = Date().addingTimeInterval(0.4)
        if openSteps.contains(id) { openSteps.remove(id) } else { openSteps.insert(id) }
    }
}

/// "+28 −9".
struct LineCounts: View {
    let added: Int
    let removed: Int
    var body: some View {
        HStack(spacing: 4) {
            if added > 0 { Text("+\(added)").foregroundStyle(Theme.good) }
            if removed > 0 { Text("−\(removed)").foregroundStyle(Theme.danger) }
        }
        .font(.system(size: 12)).monospacedDigit().fixedSize()
        .accessibilityElement().accessibilityLabel("\(added) \(added == 1 ? "line" : "lines") added, \(removed) removed")
    }
}

// MARK: What Claude made

/// A page, document or picture Claude made, with a small picture of it. A click opens it beside the chat.
struct ArtifactCard: View {
    @Environment(AppModel.self) private var model
    let link: ArtifactLink
    let chat: ChatStore
    var bytes: Int?
    @State private var hovering = false
    @State private var picture: NSImage?

    var body: some View {
        let kind = FileKind(link)
        let gone = link.url == nil && link.path.map { !FileManager.default.fileExists(atPath: $0) } == true
        let about = [link.url != nil && link.path != nil ? "\(kind.name), also on claude.ai" : kind.name, bytes.map { $0.formatted(.byteCount(style: .file)) }].compactMap { $0 }.joined(separator: " · ")
        let isOpen = chat.panel == .file(link)
        HStack(spacing: 12) {
            ZStack {
                Rectangle().fill(Theme.bubble)
                if let picture {
                    Image(nsImage: picture).resizable().scaledToFill()
                } else {
                    Image(systemName: kind == .document ? "doc.text" : kind.symbol).font(.system(size: 17)).foregroundStyle(Theme.inkTertiary)
                }
            }
            .frame(width: 76, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            VStack(alignment: .leading, spacing: 3) {
                Text(Redaction.text(link.title)).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Text(gone ? "It isn't there any more" : about).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(gone ? "" : link.path == nil ? "Open on claude.ai" : isOpen ? "Close" : "Open").font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary)).padding(.trailing, 8).fixedSize()
        }
        .padding(8)
        .background(hovering || isOpen ? AnyShapeStyle(Theme.bubble) : AnyShapeStyle(Theme.surface), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .opensOnClick {
            if link.path == nil, let url = link.url { model.openChatLink(url, from: chat.id) } else { chat.panel = isOpen ? nil : .file(link) }
        }
        .disabled(gone)
        .frame(maxWidth: 420, alignment: .leading)
        .onDrag { link.path.flatMap { NSItemProvider(contentsOf: URL(fileURLWithPath: $0)) } ?? NSItemProvider() }
        .help(gone ? "" : link.path == nil ? "Open it on claude.ai" : "Click to open it here, or drag it into another app")
        .contextMenu {
            if let page = link.url { Button("Open on claude.ai") { model.openChatLink(page, from: chat.id) } }
            if let path = link.path, !gone { FileActions(url: URL(fileURLWithPath: path)) }
        }
        .task(id: chat.changes.first { $0.path == link.path }?.lines.count) {
            // A document's own look is a white sheet with tiny text: its mark says more.
            if let path = link.path, [.page, .picture, .pdf].contains(kind) { picture = await Pictures.small(.file(path), width: 76, height: 54) ?? picture }
        }
    }
}

// MARK: Notes, questions and plans

private struct NoteRow: View {
    @Environment(AppModel.self) private var model
    let note: ChatItem.Note
    let maker: Maker
    /// The chat this is the last word in: what went wrong can be tried again.
    var again: ChatStore?

    var body: some View {
        switch note {
        case .error(let text):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(Theme.danger)
                Text(Redaction.text(text)).font(.system(size: 13)).lineSpacing(3).foregroundStyle(Theme.ink.opacity(0.88)).textSelection(.enabled)
                Spacer(minLength: 0)
                if let id = again?.id, model.toTryAgain(id) != nil { Button("Try again") { model.tryAgain(id) }.buttonStyle(QuietButtonStyle(compact: true)).fixedSize().help("Sends your last message again") }
            }
            .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        case .interrupted:
            Text("You stopped \(maker.name) here").font(.system(size: 13)).foregroundStyle(Theme.inkTertiary)
        case .summarised: Divide(words: "Earlier messages were summarised to make room")
        case .handover(_, let to): Divide(words: "\(to.name) carries on from here", maker: to)
        case .report(let report): ReportLines(report: report)
        }
    }
}

/// A line across the chat with a few words in it.
private struct Divide: View {
    let words: String
    var maker: Maker?

    var body: some View {
        HStack(spacing: 12) {
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 6) {
                if let maker { MakerMark(maker: maker, size: 12) }
                Text(words).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1)
            }
            .layoutPriority(1)
            Rectangle().fill(Theme.line).frame(height: 1)
        }
        .padding(.vertical, maker == nil ? 8 : 14)
    }
}

/// What Claude asked, and the answer.
private struct QuestionRow: View {
    let call: ToolCall
    let chat: ChatStore

    var body: some View {
        // While it's asked, the card over the writing box shows it, with its answers.
        if call.state != .running || chat.desk.asked == nil { words }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(call.questions.indices, id: \.self) { index in
                let question = call.questions[index], rtl = TextDirection.isRightToLeft(question.text)
                VStack(alignment: .leading, spacing: 5) {
                    Text(Redaction.text(question.text)).font(.system(size: 13.5, weight: .medium)).lineSpacing(3).foregroundStyle(Theme.ink).textSelection(.enabled)
                    if let answer = question.answer {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.inkTertiary)
                            Text(Redaction.text(answer)).font(.system(size: 13.5)).lineSpacing(3).foregroundStyle(Theme.inkSecondary).textSelection(.enabled)
                        }
                    } else {
                        Text(Redaction.text(question.options.joined(separator: "  ·  "))).font(.system(size: 13)).lineSpacing(3).foregroundStyle(Theme.inkTertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

/// A plan Claude wants agreed first: its start, and all of it beside the chat.
private struct PlanRow: View {
    let call: ToolCall
    let id: String
    let chat: ChatStore

    var body: some View {
        let long = call.detail.utf16.count > 900 || call.detail.utf8.lazy.filter { $0 == 0x0A }.count > 14
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Plan").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(call.state == .done ? "Agreed" : call.state == .failed ? "Not agreed" : "Waiting for you").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
                Spacer()
                Button("Read") { chat.panel = .reading(id: id, call.detail) }.buttonStyle(QuietLinkStyle()).help("Read the whole plan beside the chat")
            }
            MarkdownView(text: call.detail, size: 13.5).equatable()
                .frame(maxHeight: long ? 240 : nil, alignment: .top).clipped()
                .mask { if long { LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) } else { Color.black } }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

// MARK: At work

/// Beside a step that's under way: how long it has taken, and how much a command has printed.
private struct StepClock: View {
    @Environment(AppModel.self) private var model
    let call: ToolCall
    let chat: ChatStore

    var body: some View {
        if model.activity(of: chat.id) == .working, let began = call.began {
            HStack(spacing: 6) {
                Spinner(size: 9, quiet: true)
                TimelineView(.periodic(from: began, by: 1)) { moment in
                    let seconds = Int(moment.date.timeIntervalSince(began))
                    // Most steps are over before a clock would say anything.
                    if seconds > 1 { Text(ShortDuration.words(seconds)) }
                }
                if call.kind == .command, let lines = chat.line?.lines { Text("·"); Text(lines == 1 ? "1 line" : "\(lines) lines") }
            }
            .font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkTertiary).fixedSize()
        }
    }
}

/// While Claude works, as Claude Code itself says it: its spark, its word for it, how long since your
/// message and how much it has written. While it waits for its agents, that.
struct WorkingRow: View {
    let since: Date?
    /// Its reply is coming out above.
    var writing = false
    /// What it's on, when the steps themselves are folded away.
    var doing: String?
    let chat: ChatStore
    var maker = Maker.claude
    /// Another maker's own words for what it's doing.
    var says: String?
    @State private var appeared = Date()

    var body: some View {
        let line = maker == .claude ? chat.line : nil, waiting = line?.isWaiting == true
        let words = line?.words ?? says ?? (writing ? "Writing" : "Working")
        HStack(spacing: 8) {
            if maker == .claude { ClaudeSpark(size: 17, resting: waiting) } else { MakerPulse(maker: maker, size: 16) }
            if waiting { Text(words).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineLimit(1) } else { ShimmerText(text: words + "…", tint: maker == .claude ? Theme.accent : maker.tint) }
            HStack(spacing: 5) {
                TimelineView(.periodic(from: since ?? appeared, by: 1)) { moment in
                    Text(ShortDuration.words(Int(moment.date.timeIntervalSince(since ?? appeared))))
                }
                if let tokens = line?.tokens { Text("·"); Text("↓ \(tokens) tokens") }
                if let note = line?.note { Text("·"); Text(note) }
                if let doing { Text("·"); Text(Redaction.text(doing)).truncationMode(.tail) }
            }
            .font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkTertiary).lineLimit(1)
        }
        .frame(height: 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(waiting ? words : "\(maker.name) is working. \(doing ?? words)")
    }
}

