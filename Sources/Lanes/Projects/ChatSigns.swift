import SwiftUI
import LanesCore

/// How a project's chat stands, as one sign at the start of its row.
struct StandingSign: View {
    let standing: ChatStanding
    var maker = Maker.claude
    /// It ended on an error, or it waits for its turn.
    var failed = false
    var inLine = false
    var size: CGFloat = 14

    var body: some View {
        Group {
            switch standing {
            case .waiting where failed: symbol("exclamationmark.circle").foregroundStyle(Theme.danger)
            case .waiting: symbol("circle.lefthalf.filled").foregroundStyle(Theme.caution)
            case .working where inLine: symbol("clock").foregroundStyle(Theme.inkTertiary)
            case .working: Spinner(size: 13, maker: maker)
            case .ready: symbol("checkmark.circle.fill").foregroundStyle(Theme.good)
            case .idle: symbol("circle.dotted").foregroundStyle(Theme.inkTertiary)
            case .done: symbol("checkmark.circle").foregroundStyle(Theme.inkTertiary)
            }
        }
        .frame(width: size + 4, height: size + 4)
        .help(failed ? "Something went wrong there" : inLine ? "Waits its turn" : standing.title).accessibilityHidden(true)
    }

    private func symbol(_ name: String) -> some View { Image(systemName: name).font(.system(size: size, weight: .medium)) }
}

/// From a chat's sign down to what it made, round a corner.
struct ThreadLine: Shape {
    /// Where the sign is, how far below it the line begins, and how far it goes to the right.
    var x: CGFloat = 9
    var top: CGFloat = 23
    /// From the bottom to the line's end.
    var rise: CGFloat

    func path(in rect: CGRect) -> Path {
        let end = rect.maxY - rise, bend: CGFloat = 8
        guard end - bend > top else { return Path() }
        return Path { path in
            path.move(to: CGPoint(x: x, y: rect.minY + top))
            path.addLine(to: CGPoint(x: x, y: end - bend))
            path.addQuadCurve(to: CGPoint(x: x + bend, y: end), control: CGPoint(x: x, y: end))
            path.addLine(to: CGPoint(x: rect.maxX, y: end))
        }
    }
}

/// A group's heading: its name, how many, and an arrow that folds it.
struct GroupTitle: View {
    let title: String
    let count: Int
    let folded: Bool
    var folds = true
    let fold: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: fold) {
            HStack(spacing: 5) {
                Text(title).foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                Text("· \(count)").monospacedDigit().foregroundStyle(Theme.inkTertiary)
                if folds { Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Theme.inkTertiary).rotationEffect(.degrees(folded ? -90 : 0)) }
                Spacer(minLength: 0)
            }
            .font(.system(size: 12.5)).padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain).allowsHitTesting(folds).onHover { hovering = $0 && folds }
        .accessibilityLabel("\(title), \(count)").accessibilityValue(folds ? (folded ? "Folded" : "Open") : "").accessibilityAddTraits(.isHeader)
    }
}

/// Finds a chat by its name, what it says, what it made or whose it is.
struct ChatSearchField: View {
    @Binding var text: String
    let find: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).accessibilityHidden(true)
            TextField("", text: $text).prompt("Search chats", shown: text.isEmpty).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.ink)
                .accessibilityLabel("Search chats").onSubmit(find).onExitCommand { text = "" }
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)) }.buttonStyle(.plain).foregroundStyle(Theme.inkTertiary).help("Clear").accessibilityLabel("Clear the search") }
        }
        .padding(.leading, 14).padding(.trailing, 14).frame(height: 36)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

extension AppModel {
    /// Where a chat stands in its project's lists: one that ended by asking the person something waits for them,
    /// until they answer or mark it done.
    func stands(_ record: SessionRecord) -> ChatStanding {
        let standing = standing(record)
        return [.ready, .idle].contains(standing) && ProjectDesk.shared.glances[record.id]?.asks != nil ? .waiting : standing
    }

    /// Finished or answered, and nobody has looked.
    func isNews(_ id: UUID) -> Bool { [.finished, .unread].contains(mark(id)) }

    /// How many of its chats wait for the person or have something new.
    func calls(in project: LanesProject) -> Int { chats(in: project).filter { [.waiting, .ready].contains(stands($0)) || isNews($0.id) }.count }

    /// Return in the search: the first one it found.
    func openFirst(_ query: String, in project: LanesProject, full: Bool = false) {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty,
              let first = ChatStanding.groups(chats(in: project).filter { matches($0, query) }, standing: stands).first?.chats.first else { return }
        if full { show(first.id) } else { openChat(first.id, in: project) }
    }

    /// Whether a chat has every word that's looked for in its name, its agent's, its last words or what it made.
    func matches(_ record: SessionRecord, _ query: String) -> Bool {
        let glance = ProjectDesk.shared.glances[record.id]
        let texts = [title(of: record.id), record.maker.name, glance?.said, glance?.asked, glance?.asks, outcome(record.id), reports[record.id]?.pullRequest?.label].compactMap { $0 } + (glance?.made.map(\.title) ?? [])
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { word in texts.contains { $0.localizedStandardContains(word) } }
    }

    /// Why a chat was found, when neither its name nor its line (`shown`) says so.
    func reason(_ record: SessionRecord, _ query: String, shown: String) -> String? {
        let glance = ProjectDesk.shared.glances[record.id], seen = [title(of: record.id), record.maker.name, shown, reports[record.id]?.pullRequest?.label ?? ""]
        guard let word = query.split(whereSeparator: \.isWhitespace).first(where: { word in !seen.contains { $0.localizedStandardContains(word) } }) else { return nil }
        return [glance?.said, outcome(record.id), glance?.asked.map { "You: \($0)" }].compactMap { $0 }.first { $0.localizedStandardContains(word) }
            ?? glance?.made.first { $0.title.localizedStandardContains(word) }.map { "Made \($0.title)" }
    }
}
