import SwiftUI
import AppKit
import LanesCore

/// An entry that came while you watched fades in, once.
struct Arrives: ViewModifier {
    let id: String
    let chat: ChatStore
    @State private var here: Bool

    init(id: String, chat: ChatStore) {
        self.id = id
        self.chat = chat
        _here = State(initialValue: !chat.arrived.contains(id) || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    func body(content: Content) -> some View {
        content.opacity(here ? 1 : 0).offset(y: here ? 0 : 5).onAppear {
            chat.arrived.remove(id)
            if !here { withAnimation(.easeOut(duration: 0.28)) { here = true } }
        }
    }
}

/// Beside a step that went on in the background: whether it still does.
struct InBackground: View {
    @Environment(AppModel.self) private var model
    let id: String
    let chat: ChatStore

    var body: some View {
        let running = chat.tasks.first { $0.id == id }?.isRunning(since: model.terminals[chat.id]?.isRunning == true ? model.startedAt(chat.id) : nil) == true
        HStack(spacing: 5) {
            if running { Spinner(size: 9, quiet: true) }
            Text(running ? "Running in the background" : "In the background")
        }
        .font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).fixedSize()
    }
}

/// Above the writing box: what's going on beside the conversation, Claude's own to-do list, and
/// what has changed. Nothing going on, nothing there.
struct UnderWayCard: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore
    /// When its Claude Code was started; nil when it isn't running.
    let since: Date?
    let working: Bool
    let compact: Bool

    var body: some View {
        let running = chat.tasks.filter { $0.isRunning(since: since) }
        // Finished ones stay in the list while it's open, and for as long as another one runs.
        let recent = chat.tasks.filter { task in since.map { (task.started ?? .distantPast) >= $0.addingTimeInterval(-5) } ?? false }
        let left = chat.todos.filter { $0.state != .done }.count
        // A list that was left behind when the conversation stopped says nothing about now.
        let todos = since != nil && (left > 0 || working) ? chat.todos : []
        let showsTasks = !running.isEmpty || (chat.openList == .tasks && !recent.isEmpty)
        if showsTasks || !todos.isEmpty || !chat.changes.isEmpty {
            VStack(spacing: 0) {
                switch chat.openList {
                case .todos where !todos.isEmpty: list(todos.count) { ForEach(todos) { TodoRow(item: $0, working: working) } }
                case .tasks where showsTasks: list(recent.count) { ForEach(recent.reversed()) { TaskRow(task: $0, since: since, chat: chat) } }
                default: EmptyView()
                }
                // The most that fits: first what Claude is on now gives way, then the words.
                ViewThatFits(in: .horizontal) {
                    ForEach(compact ? [1, 0] : [2, 1, 0], id: \.self) { room in
                        HStack(spacing: 2) {
                            if !todos.isEmpty { todoButton(todos, room: room) }
                            if showsTasks { taskButton(running.count, room: room) }
                            if let site = running.reversed().compactMap({ chat.sites[$0.id] }).first { siteButton(site, room: room) }
                            if !chat.changes.isEmpty { ChangesButton(chat: chat, alone: todos.isEmpty && !showsTasks, room: room) } else { Spacer(minLength: 0) }
                        }
                    }
                }
                .padding(.horizontal, 5).frame(height: 34)
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .animation(.easeOut(duration: 0.16), value: chat.openList)
            .transition(.opacity)
        }
    }

    private func list(_ count: Int, @ViewBuilder _ rows: () -> some View) -> some View {
        VStack(spacing: 0) {
            ScrollView { VStack(alignment: .leading, spacing: 0) { rows() }.padding(.horizontal, 5).padding(.vertical, 5) }
                .frame(height: min(CGFloat(count) * 28 + 10, compact ? 122 : 206))
            Rectangle().fill(Theme.line).frame(height: 1)
        }
        .transition(.opacity)
    }

    private func todoButton(_ todos: [TodoItem], room: Int) -> some View {
        let done = todos.filter { $0.state == .done }.count, now = todos.first { $0.state == .doing }
        return SegmentButton(open: chat.openList == .todos, help: chat.openList == .todos ? "Hide Claude's list" : "Show Claude's list") {
            chat.openList = chat.openList == .todos ? nil : .todos
        } label: {
            ProgressRing(share: Double(done) / Double(max(1, todos.count)))
            Text("\(done) of \(todos.count)").monospacedDigit().foregroundStyle(Theme.inkSecondary).fixedSize()
            if room == 2, let now, chat.openList != .todos {
                let words = now.doing ?? now.text
                Text(Redaction.text(words.count > 42 ? words.prefix(40).trimmingCharacters(in: .whitespaces) + "…" : words)).foregroundStyle(Theme.ink).lineLimit(1).fixedSize()
            }
        }
        .accessibilityLabel("Claude's list, \(done) of \(todos.count) done")
    }

    /// The site Claude is running, to look at beside the chat.
    private func siteButton(_ url: URL, room: Int) -> some View {
        SegmentButton(open: chat.panel == .site(url), help: "See \(LocalSite.name(url)) beside the chat") {
            chat.panel = chat.panel == .site(url) ? nil : .site(url)
        } label: {
            Image(systemName: "globe").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
            if room > 0 { Text(LocalSite.name(url)).foregroundStyle(Theme.inkSecondary).lineLimit(1).fixedSize() }
        }
        .accessibilityLabel("Preview \(LocalSite.name(url))")
    }

    private func taskButton(_ count: Int, room: Int) -> some View {
        let running = chat.tasks.filter { $0.isRunning(since: since) }, agents = running.filter { $0.kind == .helper }.count, flows = running.filter { $0.kind == .workflow }
        // One sort of thing is called by its name.
        let words = count > 0 && agents == count ? (count == 1 ? "1 agent" : "\(count) agents")
            : count == 1 && flows.count == 1 ? flows[0].name ?? "1 workflow" : "\(count) in the background"
        return SegmentButton(open: chat.openList == .tasks, help: "What goes on in the background") {
            chat.openList = chat.openList == .tasks ? nil : .tasks
        } label: {
            if count == 1, let flow = flows.first, let progress = chat.workflows[flow.id] { ProgressRing(share: Double(progress.done) / Double(max(1, progress.agents.count))) }
            else if count > 0 { if agents > 0 || !flows.isEmpty { ClaudeSpark(size: 14) } else { Spinner(size: 11, quiet: true) } } else { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.good) }
            Text(count == 0 ? "All done" : room == 0 ? "\(count)" : words).foregroundStyle(Theme.inkSecondary).fixedSize()
        }
    }
}

private struct SegmentButton<Label: View>: View {
    let open: Bool
    let help: String
    let act: () -> Void
    @ViewBuilder let label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: act) {
            HStack(spacing: 7) { label }
                .font(.system(size: 13)).padding(.horizontal, 8).frame(height: 24)
                .background(open ? AnyShapeStyle(Theme.selected) : hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(help)
    }
}

/// How far along: a ring that fills.
private struct ProgressRing: View {
    let share: Double
    var body: some View {
        ZStack {
            Circle().stroke(Theme.selected, lineWidth: 2)
            Circle().trim(from: 0, to: share).stroke(Theme.inkSecondary, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: 11, height: 11).animation(.easeOut(duration: 0.3), value: share).accessibilityHidden(true)
    }
}

private struct TodoRow: View {
    let item: TodoItem
    let working: Bool

    var body: some View {
        HStack(spacing: 9) {
            Group {
                switch item.state {
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.inkTertiary)
                case .doing where working: Spinner(size: 11, quiet: true)
                case .doing: Image(systemName: "circle.lefthalf.filled").foregroundStyle(Theme.inkSecondary)
                case .waiting: Image(systemName: "circle").foregroundStyle(Theme.inkTertiary)
                }
            }
            .font(.system(size: 12)).frame(width: 14)
            Text(Redaction.text(item.state == .doing ? item.doing ?? item.text : item.text)).lineLimit(1).truncationMode(.tail)
                .strikethrough(item.state == .done, color: Theme.inkTertiary.resolvedLine)
                .foregroundStyle(item.state == .doing ? AnyShapeStyle(Theme.ink) : item.state == .done ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.inkSecondary))
            Spacer(minLength: 0)
        }
        .font(.system(size: 13)).padding(.horizontal, 8).frame(height: 28)
        .help(item.text)
        .accessibilityElement(children: .combine)
        .accessibilityValue(item.state == .done ? "Done" : item.state == .doing ? "Under way" : "Waiting")
    }
}

private extension Theme.Adaptive {
    /// A line through words can't take an adaptive style.
    var resolvedLine: Color { Color.secondary.opacity(0.5) }
}

private struct TaskRow: View {
    let task: SideTask
    let since: Date?
    let chat: ChatStore
    @State private var hovering = false

    /// What an agent is on, or how far a workflow is.
    private var doing: String? {
        guard task.isRunning(since: since) else { return nil }
        switch task.kind {
        case .helper: return chat.agents[task.id]?.now
        case .workflow: return chat.workflows[task.id].map { "\($0.done) of \($0.agents.count) agents done" }
        case .command, .watch: return nil
        }
    }

    private var tokens: Int? {
        switch task.kind {
        case .helper: chat.agents[task.id]?.tokens ?? task.spent?.tokens
        case .workflow: chat.workflows[task.id]?.tokens
        case .command, .watch: nil
        }
    }

    var body: some View {
        Button { chat.panel = .task(id: task.id, title: task.paneTitle) } label: {
            HStack(spacing: 9) {
                TaskMark(task: task, since: since).frame(width: 14)
                Text(Redaction.text(task.paneTitle)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                Text(Redaction.text(doing ?? task.kind.name)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                if let tokens, tokens > 0 { Text(AgentProgress.short(tokens)).monospacedDigit().foregroundStyle(Theme.inkTertiary).help("\(tokens) tokens") }
                TaskTime(task: task, since: since).foregroundStyle(Theme.inkTertiary)
            }
            .font(.system(size: 13)).padding(.horizontal, 8).frame(height: 28)
            .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(task.detail.isEmpty ? task.title : String(task.detail.prefix(400)))
    }
}

extension SideTask.Kind {
    var name: String {
        switch self {
        case .command: "Command"
        case .helper: "Agent"
        case .workflow: "Workflow"
        case .watch: "Watching"
        }
    }
}

struct TaskMark: View {
    let task: SideTask
    let since: Date?

    var body: some View {
        if task.isRunning(since: since) {
            if task.kind == .helper || task.kind == .workflow { ClaudeSpark(size: 14) } else { Spinner(size: 11, quiet: true) }
        } else {
            switch task.state {
            case .done: Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.good).accessibilityLabel("Done")
            case .failed: Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.danger).accessibilityLabel("Failed")
            case .stopped, .running: Image(systemName: "stop.fill").font(.system(size: 8)).foregroundStyle(Theme.inkTertiary).accessibilityLabel("Stopped")
            }
        }
    }
}

/// How long it has run, or ran.
struct TaskTime: View {
    let task: SideTask
    let since: Date?

    var body: some View {
        if let started = task.started {
            if task.isRunning(since: since) {
                TimelineView(.periodic(from: started, by: 1)) { Text(ShortDuration.words(Int($0.date.timeIntervalSince(started)))).monospacedDigit() }
            } else if let ended = task.ended {
                Text(ShortDuration.words(Int(ended.timeIntervalSince(started)))).monospacedDigit()
            }
        }
    }
}

/// "3 files changed +42 −7": opens every change beside the chat.
private struct ChangesButton: View {
    let chat: ChatStore
    /// Nothing else on the card: it takes the whole width.
    let alone: Bool
    /// 2: all of it; 1: without the words on the button; 0: only the counts.
    let room: Int
    @State private var hovering = false

    var body: some View {
        let added = chat.changes.reduce(0) { $0 + $1.added }, removed = chat.changes.reduce(0) { $0 + $1.removed }
        let open = chat.panel == .changes(nil), count = chat.changes.count
        Button { chat.panel = open ? nil : .changes(nil) } label: {
            HStack(spacing: 8) {
                if alone {
                    Image(systemName: "plus.forwardslash.minus").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary).padding(.leading, 7)
                } else { Spacer(minLength: 8) }
                if alone || room > 0 { Text(count == 1 ? "1 file" + (alone ? " changed" : "") : "\(count) files" + (alone ? " changed" : "")).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary) }
                LineCounts(added: added, removed: removed).padding(.trailing, alone || room == 2 ? 0 : 8)
                if alone { Spacer(minLength: 8) }
                if alone || room == 2 {
                    Text(open ? "Hide changes" : "View changes").font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(hovering ? AnyShapeStyle(Theme.selected) : AnyShapeStyle(Theme.hover), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            .lineLimit(1).fixedSize(horizontal: !alone, vertical: false).frame(maxWidth: .infinity, alignment: alone ? .leading : .trailing)
            .frame(height: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help("See every change in this conversation")
    }
}
