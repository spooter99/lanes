import SwiftUI
import LanesCore

/// News of a project's chats in its own conversation: over the words its agent says about it, a small line for
/// each chat, joined to them by a corner. A click opens the chat.
struct ReportLines: View {
    let report: ProjectReport

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(report.lines) { ReportLine(line: $0) }
        }
        .padding(.leading, 13)
        .background(alignment: .leading) {
            NewsCorner().stroke(Theme.inkTertiary.opacity(0.5), lineWidth: 1).frame(width: 12).padding(.leading, 1).padding(.bottom, -3).accessibilityHidden(true)
        }
    }
}

/// Up from the words and round to the first line.
private struct NewsCorner: Shape {
    func path(in rect: CGRect) -> Path {
        let top = rect.minY + 12, bend: CGFloat = 7
        return Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: top + bend))
            path.addQuadCurve(to: CGPoint(x: rect.minX + bend, y: top), control: CGPoint(x: rect.minX, y: top))
            path.addLine(to: CGPoint(x: rect.maxX, y: top))
        }
    }
}

private struct ReportLine: View {
    @Environment(AppModel.self) private var model
    let line: ProjectReport.Line
    @State private var hovering = false

    var body: some View {
        let chat = model.records.first { $0.id.short == line.chat }, name = chat.map { model.title(of: $0.id) } ?? line.title, lit = hovering && chat != nil
        Button { open(chat) } label: {
            HStack(spacing: 6) {
                if let chat { MakerMark(maker: chat.maker, size: 11) } else { Image(systemName: "text.bubble").font(.system(size: 10)).foregroundStyle(Theme.inkTertiary) }
                Text(Redaction.text(name)).foregroundStyle(lit ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary)).lineLimit(1).truncationMode(.middle)
                // Finished is the usual thing: only the rest is worth a word.
                if line.what != .finished { Text(line.says).foregroundStyle(line.what == .failed ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.caution)).fixedSize() }
                if let changed = line.changed { Text(changed).monospacedDigit().foregroundStyle(Theme.inkTertiary).lineLimit(1).layoutPriority(-1) }
                if chat != nil { Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.inkTertiary).opacity(lit ? 1 : 0).accessibilityHidden(true) }
            }
            .font(.system(size: 12.5)).padding(.horizontal, 6).frame(height: 24)
            .background(lit ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.disabled(chat == nil)
        .help(chat == nil ? "This chat isn't in Lanes any more" : line.words.map { Redaction.text($0) } ?? "Open the chat")
        .accessibilityLabel("\(name) \(line.says)").accessibilityHint(chat == nil ? "" : "Opens the chat")
    }

    /// Beside this conversation, with its project's other chats.
    private func open(_ chat: SessionRecord?) {
        guard let chat else { return }
        if let project = model.project(chat.project) { model.openChat(chat.id, in: project) } else { model.goTo(chat.id) }
    }
}

/// Over the writing box of a project's conversation: its chats have news, and it waits for the person.
struct NewsWaits: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore

    var body: some View {
        let count = model.newsWaiting(in: chat.id), agent = model.maker(of: chat.id).name
        if count > 0 {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: "tray.full").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
                Text("\(count == 1 ? "A chat has" : "\(count) chats have") news. \(agent) hears it once you write here.").font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Tell \(agent) now") { model.tellNow(in: chat.id) }.buttonStyle(QuietButtonStyle(compact: true)).fixedSize()
                    .help("\(agent) reads what came of them and answers here")
            }
            .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            .accessibilityElement(children: .contain)
        }
    }
}
