import SwiftUI
import AppKit
import LanesCore

extension AppModel {
    /// Sends what's been said about the changed lines, as one message. It waits like any other while
    /// Claude is busy.
    func sendComments(_ id: UUID) {
        let chat = chat(id)
        chat.addComment()
        guard !chat.comments.isEmpty else { return }
        // Written in the box too: they go together, as its own Send does.
        if chat.hasCursor, chat.hasWritten { sendWritten(id); return }
        if let record = records.first(where: { $0.id == id }), openElsewhere(record) { requestResume(record); return }
        let message = LineComment.message(chat.comments, in: folder(of: id)?.path)
        chat.comments = []
        sendMessage(message, to: id)
    }
}

extension ChatStore {
    /// Something in the box itself: words or files.
    var hasWritten: Bool { !files.isEmpty || !draft.allSatisfy(\.isWhitespace) }

    func startComment(on change: FileChange, at index: Int, editing comment: LineComment? = nil) {
        // Clicking the same line again keeps what's being written.
        guard commenting?.path != change.path || commenting?.index != index || commenting?.id != comment?.id else { return }
        addComment()
        commenting = Commenting(path: change.path, index: index, id: comment?.id, words: comment?.words ?? "")
    }

    /// Puts the comment being written among the others; an empty one goes away.
    func addComment() {
        guard let writing = commenting else { return }
        commenting = nil
        let words = writing.words.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = writing.id, let known = comments.firstIndex(where: { $0.id == id }) {
            if words.isEmpty { comments.remove(at: known) } else { comments[known].words = words }
        } else if !words.isEmpty, let change = changes.first(where: { $0.path == writing.path }), change.lines.indices.contains(writing.index) {
            comments.append(LineComment(on: change, at: writing.index, words: words))
        }
    }
}

/// A changed line whose number turns into a plus under the pointer.
struct TakesComments: ViewModifier {
    let act: (() -> Void)?
    @State private var hovering = false

    func body(content: Content) -> some View {
        if let act {
            content
                .overlay(alignment: .topLeading) { if hovering { plus(act) } }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .accessibilityAction(named: "Comment", act)
        } else { content }
    }

    private func plus(_ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: "plus").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.canvasSolid)
                .frame(width: 18, height: 16).background(Theme.ink, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .frame(width: 38, height: 19, alignment: .trailing).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Comment on this line").accessibilityLabel("Comment on this line")
    }
}

/// What's said about one line, under it: the comments, and the box one is being written in.
struct LineTalk: View {
    let change: FileChange
    let index: Int
    /// Already found for this line.
    let comments: [LineComment]
    let chat: ChatStore

    var body: some View {
        let writing = chat.commenting.flatMap { $0.path == change.path && $0.index == index ? $0 : nil }
        if !comments.isEmpty || writing != nil {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(comments) { comment in
                    if comment.id == writing?.id { CommentBox(chat: chat) } else {
                        CommentRow(comment: comment, edit: { chat.startComment(on: change, at: index, editing: comment) }) { chat.comments.removeAll { $0.id == comment.id } }
                    }
                }
                if let writing, writing.id == nil { CommentBox(chat: chat) }
            }
            .padding(.leading, 36).padding(.trailing, 12).padding(.vertical, 6)
            .environment(\.layoutDirection, .leftToRight)
        }
    }
}

struct CommentRow: View {
    let comment: LineComment
    /// nil once its line is gone.
    var edit: (() -> Void)?
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        let rtl = TextDirection.isRightToLeft(comment.words)
        HStack(alignment: .top, spacing: 8) {
            Text(Redaction.text(comment.words)).font(.system(size: 13)).lineSpacing(3).foregroundStyle(Theme.ink).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            HStack(spacing: 0) {
                if let edit {
                    Button(action: edit) { Image(systemName: "pencil") }.help("Change this comment").accessibilityLabel("Change this comment")
                }
                Button(action: remove) { Image(systemName: "xmark") }.help("Remove this comment").accessibilityLabel("Remove this comment")
            }
            .buttonStyle(RowIconStyle()).opacity(hovering ? 1 : 0).padding(.vertical, -3)
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 8)
        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .contentShape(Rectangle()).onHover { hovering = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel("Your comment")
    }
}

/// Where a comment is written: Return adds it, ⌘Return sends them all.
private struct CommentBox: View {
    let chat: ChatStore
    @FocusState private var focused: Bool

    var body: some View {
        let words = Binding(get: { chat.commenting?.words ?? "" }, set: { chat.commenting?.words = $0 })
        let editing = chat.commenting?.id != nil, empty = words.wrappedValue.allSatisfy(\.isWhitespace)
        VStack(alignment: .leading, spacing: 8) {
            TextField("", text: words, axis: .vertical).textFieldStyle(.plain).lineLimit(1...8)
                .font(.system(size: 13)).foregroundStyle(Theme.ink).focused($focused)
                .prompt("What should change here?", shown: words.wrappedValue.isEmpty)
                .onSubmit { chat.addComment() }
                .onKeyPress(.escape) { chat.commenting = nil; return .handled }
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                Button("Cancel") { chat.commenting = nil }.buttonStyle(PaneButtonStyle()).help("Leave it (Escape)")
                Button(editing ? "Save" : "Comment") { chat.addComment() }.buttonStyle(QuietButtonStyle(compact: true)).disabled(empty && !editing)
                    .help(editing ? "Save the comment (Return)" : "Add the comment (Return). They go together.")
            }
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.top, 10).padding(.bottom, 8)
        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).strokeBorder(Theme.inkTertiary.opacity(0.6), lineWidth: 1))
        .onAppear { DispatchQueue.main.async { focused = true } }
        .accessibilityElement(children: .contain).accessibilityLabel("New comment")
    }
}

/// At the foot of the changes: how many comments wait, and the button that sends them.
struct CommentsBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.paneInstead) private var instead
    let chat: ChatStore
    let shown: Bool

    var body: some View {
        let count = chat.comments.count + (chat.commenting.map { $0.id == nil && !$0.words.allSatisfy(\.isWhitespace) } == true ? 1 : 0)
        if count > 0 {
            HStack(spacing: 4) {
                Text(count == 1 ? "It goes to \(model.maker(of: chat.id).name) as a message" : "They go to \(model.maker(of: chat.id).name) as one message").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1)
                Spacer(minLength: 8)
                Button("Discard") { chat.comments = []; chat.commenting = nil }.buttonStyle(PaneButtonStyle()).help("Remove every comment")
                Button(count == 1 ? "Send comment" : "Send \(count) comments") {
                    model.sendComments(chat.id)
                    // The panel has the chat's place: back to it, where Claude answers.
                    if instead { chat.panel = nil }
                }
                    .buttonStyle(QuietButtonStyle()).keyboardShortcut(.return, modifiers: .command).disabled(!shown)
                    .help("Send now (⌘Return)")
            }
            .padding(.leading, 14).padding(.trailing, 8).frame(height: 48)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
            .transition(.opacity)
        }
    }
}

extension LineComment {
    static func count(_ count: Int) -> String { count == 1 ? "1 comment" : "\(count) comments" }
}

/// In the writing box: the comments that go with the next message.
struct CommentsChip: View {
    let chat: ChatStore
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 7) {
            Button { chat.panel = .changes(chat.comments.first?.path) } label: {
                HStack(spacing: 7) {
                    Image(systemName: "text.bubble").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                    Text(LineComment.count(chat.comments.count) + " on the changes").font(.system(size: 12.5)).foregroundStyle(Theme.ink).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Show the comments. They go with your next message.")
            Button { chat.comments = [] } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkTertiary))
                    .frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Remove the comments").accessibilityLabel("Remove the comments")
        }
        .padding(.leading, 10).padding(.trailing, 5).frame(height: 28)
        .background(Theme.hover, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .onHover { hovering = $0 }
    }
}
