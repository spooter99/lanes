import SwiftUI
import LanesCore

/// Whether something Claude started still runs, and the clock and the sums beside it.
struct AtWork: View {
    let started: Date?
    let running: Bool
    var seconds: Int?
    var tokens: Int?
    var agents: Int?

    var body: some View {
        HStack(spacing: 5) {
            if running, let started {
                TimelineView(.periodic(from: started, by: 1)) { Text(ShortDuration.words(Int($0.date.timeIntervalSince(started)))) }
            } else if let seconds { Text(ShortDuration.words(seconds)) }
            if let agents { dot; Text(agents == 1 ? "1 agent" : "\(agents) agents") }
            if let tokens, tokens > 0 { dot; Text("\(AgentProgress.short(tokens)) tokens") }
        }
        .font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkTertiary).lineLimit(1).fixedSize()
    }

    private var dot: some View { Text("·").accessibilityHidden(true) }
}

/// How one agent, or a workflow, is doing.
struct AgentMark: View {
    enum State { case waiting, running, done, failed, stopped }
    let state: State

    var body: some View {
        Group {
            switch state {
            case .waiting: Circle().strokeBorder(Theme.inkTertiary, lineWidth: 1.2).frame(width: 9, height: 9).accessibilityLabel("Not begun yet")
            case .running: ClaudeSpark(size: 14).accessibilityHidden(false).accessibilityLabel("At work")
            case .done: Image(systemName: "checkmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.good).accessibilityLabel("Done")
            case .failed: Image(systemName: "xmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.danger).accessibilityLabel("Failed")
            case .stopped: Image(systemName: "stop.fill").font(.system(size: 8.5)).foregroundStyle(Theme.inkTertiary).accessibilityLabel("Stopped")
            }
        }
        .frame(width: 16, height: 16)
    }
}

/// An agent Claude handed work to: what for, what it's doing now, and how far it is. A click opens its
/// own conversation beside the chat.
struct AgentStep: View {
    @Environment(AppModel.self) private var model
    let call: ToolCall
    let chat: ChatStore
    @State private var hovering = false

    var body: some View {
        let id = call.helper ?? call.task ?? chat.startedAgents[call.toolId]
        let task = call.task.flatMap { id in chat.tasks.first { $0.id == id } }
        let since = model.terminals[chat.id]?.isRunning == true && model.showsClaude(chat.id) ? model.startedAt(chat.id) : nil
        let progress = id.flatMap { chat.agents[$0] }
        let state = Self.state(call, task, since: since)
        let spent = task?.spent ?? call.spent
        let title = call.words.isEmpty ? call.title : call.words
        AgentLine(title: title, sort: call.agent, state: state, now: state == .running ? progress?.now ?? "Starting" : nil) {
            AtWork(started: progress?.started ?? call.began, running: state == .running,
                   seconds: spent?.seconds ?? progress.flatMap { p in p.started.flatMap { start in p.last.map { Int($0.timeIntervalSince(start)) } } },
                   tokens: progress.map(\.tokens).flatMap { $0 > 0 ? $0 : nil } ?? spent?.tokens)
        } open: {
            guard let id else { return }
            if task != nil { chat.panel = .task(id: id, title: title) }
            else if let file = chat.helperFile(id) { chat.panel = .helper(file: file, title: title) }
        }
        .disabled(id == nil)
        .help(call.detail.isEmpty ? title : String(call.detail.prefix(500)))
        .onAppear { if let id { chat.want(agent: id) } }
        .onChange(of: id) { _, id in if let id { chat.want(agent: id) } }
    }

    static func state(_ call: ToolCall, _ task: SideTask?, since: Date?) -> AgentMark.State {
        if let task {
            if task.isRunning(since: since) { return .running }
            switch task.state {
            case .done: return .done
            case .failed: return .failed
            case .running, .stopped: return .stopped
            }
        }
        switch call.state {
        case .running: return since == nil ? .stopped : .running
        case .done: return .done
        case .failed: return .failed
        }
    }
}

/// The look of one agent, in the chat and in a workflow: its mark, its name and sort, what it's doing,
/// and its sums on the right.
struct AgentLine<Sums: View>: View {
    let title: String
    var sort: String?
    let state: AgentMark.State
    var now: String?
    /// In a workflow's list: no card of its own.
    var plain = false
    @ViewBuilder let sums: Sums
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 9) {
                AgentMark(state: state).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(Redaction.text(title)).font(.system(size: 13, weight: plain ? .regular : .medium)).foregroundStyle(state == .waiting ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.ink)).lineLimit(1).truncationMode(.tail)
                        if let sort { Text(sort).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1).layoutPriority(-1) }
                    }
                    if let now {
                        Text(Redaction.text(now)).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.tail)
                            .contentTransition(.opacity).animation(.easeOut(duration: 0.2), value: now)
                    }
                }
                Spacer(minLength: 10)
                sums.padding(.top, 1)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.inkTertiary).opacity(hovering ? 1 : 0.35).padding(.top, 4)
            }
            .padding(.horizontal, plain ? 8 : 12).padding(.vertical, plain ? 5 : 8)
            .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: plain ? 7 : 10, style: .continuous))
            .background(plain ? AnyShapeStyle(.clear) : AnyShapeStyle(Theme.surface), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityHint("Opens what it did")
    }
}

/// A workflow in the chat: how far it is, and under it its phases with every agent in them. Once it's
/// over only its first lines stay, until it's opened again.
struct WorkflowCard: View {
    @Environment(AppModel.self) private var model
    let call: ToolCall
    let chat: ChatStore
    /// Opened or closed by hand.
    @State private var chosen: Bool?
    @State private var hovering = false

    var body: some View {
        let task = call.task.flatMap { id in chat.tasks.first { $0.id == id } }
        let since = model.terminals[chat.id]?.isRunning == true && model.showsClaude(chat.id) ? model.startedAt(chat.id) : nil
        let state = AgentStep.state(call, task, since: since)
        let progress = task.flatMap { chat.workflows[$0.id] } ?? WorkflowProgress()
        let open = chosen ?? (state == .running)
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.16)) { chosen = !open } } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 9) {
                        AgentMark(state: state).padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Text(Redaction.text(task?.name ?? call.agent ?? "Workflow")).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                                Text("Workflow").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).fixedSize()
                            }
                            Text(Redaction.text(call.words)).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 10)
                        AtWork(started: task?.started ?? call.began, running: state == .running,
                               seconds: progress.seconds ?? task.flatMap { t in t.started.flatMap { start in t.ended.map { Int($0.timeIntervalSince(start)) } } },
                               tokens: progress.tokens, agents: state == .running || progress.agents.isEmpty ? nil : progress.agents.count).padding(.top, 1)
                        StepChevron(open: open).padding(.top, 4)
                    }
                    if state == .running { WorkflowBar(progress: progress).padding(.leading, 25) }
                }
                .padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityLabel("Workflow \(task?.name ?? ""), \(progress.done) of \(progress.agents.count) agents done").accessibilityHint(open ? "Hides its agents" : "Shows its agents")
            if open {
                Rectangle().fill(Theme.line).frame(height: 1).padding(.horizontal, 12)
                WorkflowParts(progress: progress, state: state, chat: chat).padding(.horizontal, 6).padding(.vertical, 8)
            }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: hovering ? 1 : 0))
        .onAppear { if let id = task?.id { chat.want(workflow: id) } }
        .contextMenu { if let task { Button("Open Beside the Chat") { chat.panel = .task(id: task.id, title: task.paneTitle) } } }
    }
}

extension SideTask {
    /// A workflow goes by its own name; what it's for is said under it.
    var paneTitle: String { kind == .workflow ? name ?? title : title }
}

/// How many of a workflow's agents are done, of those that have begun.
struct WorkflowBar: View {
    let progress: WorkflowProgress

    var body: some View {
        let total = progress.agents.count, share = total == 0 ? 0 : Double(progress.done) / Double(total)
        HStack(spacing: 10) {
            Capsule().fill(Theme.selected).frame(height: 4)
                .overlay(alignment: .leading) { GeometryReader { geo in Capsule().fill(Theme.accent).frame(width: max(share > 0 ? 4 : 0, geo.size.width * share)) } }
                .animation(.easeOut(duration: 0.35), value: share)
            Text(total == 0 ? "Starting" : "\(progress.done) of \(total)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkSecondary).fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

/// A workflow's phases, and the agents in each. A long phase shows those at work first.
struct WorkflowParts: View {
    let progress: WorkflowProgress
    /// The workflow's own state: an agent nothing more is heard of ended as it did.
    let state: AgentMark.State
    let chat: ChatStore
    @State private var whole: Set<String> = []
    private static let few = 8

    private var running: Bool { state == .running }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if progress.agents.isEmpty {
                Text(running ? "Starting its first agents" : "It had no agents").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).padding(.horizontal, 8)
            }
            ForEach(Array(progress.parts.enumerated()), id: \.offset) { _, part in
                VStack(alignment: .leading, spacing: 1) {
                    if let phase = part.phase { heading(phase, part.agents) }
                    let all = whole.contains(part.phase ?? "") || part.agents.count <= Self.few
                    let shown = all ? part.agents : Array((part.agents.filter { $0.state == .running } + part.agents.filter { $0.state != .running }).prefix(Self.few))
                    ForEach(shown) { agent in line(agent) }
                    if !all {
                        Button("Show all \(part.agents.count)") { whole.insert(part.phase ?? "") }.buttonStyle(QuietLinkStyle()).padding(.leading, 33).padding(.vertical, 3)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heading(_ phase: String, _ agents: [WorkflowProgress.Agent]) -> some View {
        let done = state == .done ? agents.count : agents.count { $0.state != .running }
        return HStack(spacing: 7) {
            Text(phase).font(.system(size: 12, weight: .medium)).foregroundStyle(agents.isEmpty ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.inkSecondary))
            Text(agents.isEmpty ? (running ? "Next" : "Not reached") : "\(done) of \(agents.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkTertiary)
        }
        .padding(.horizontal, 8).padding(.bottom, 2).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    private func line(_ agent: WorkflowProgress.Agent) -> some View {
        let state: AgentMark.State = switch agent.state {
        case .running: self.state
        case .done: .done
        case .failed: .failed
        }
        return AgentLine(title: agent.label, state: state, now: state == .running ? agent.progress.now ?? "Starting" : nil, plain: true) {
            AtWork(started: agent.progress.started, running: state == .running, seconds: agent.seconds, tokens: agent.progress.tokens)
        } open: { chat.panel = .helper(file: agent.file, title: agent.label) }
    }
}
