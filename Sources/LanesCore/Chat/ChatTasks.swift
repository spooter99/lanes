import Foundation

/// Something Claude started that goes on beside the conversation: a command left running, a helper,
/// a workflow.
public struct SideTask: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case command, helper, workflow, watch }
    public enum State: Equatable, Sendable { case running, done, failed, stopped }

    /// Claude Code's own id for it.
    public let id: String
    public var kind: Kind
    public var title: String
    /// The command, or what the helper was asked.
    public var detail: String
    public var started: Date?
    public var ended: Date?
    public var state: State = .running
    /// Where a command's output goes as it runs.
    public var output: String?
    /// Where a workflow's helpers keep their conversations.
    public var folder: String?
    /// What a helper answered with.
    public var answer: String?
    /// A workflow's own name, or an agent's sort.
    public var name: String?
    public var spent: Spent?

    public init(id: String, kind: Kind, title: String, detail: String = "", started: Date? = nil, output: String? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.started = started
        self.output = output
    }

    /// Whether it can still be running: tasks end with the Claude Code that started them.
    public func isRunning(since launch: Date?) -> Bool {
        guard state == .running, let launch else { return false }
        return started.map { $0 >= launch.addingTimeInterval(-5) } ?? true
    }

    /// The notes Claude Code leaves when tasks end.
    struct Ending: Equatable {
        var id: String
        var state: State
        var answer: String?
        var spent: Spent?
    }

    static func endings(in text: String) -> [Ending] {
        guard text.contains("<task-notification>") else { return [] }
        return text.components(separatedBy: "<task-notification>").dropFirst().compactMap { part in
            let note = part.components(separatedBy: "</task-notification>")[0]
            // Watching reports as it goes, without a status: it isn't over.
            guard let id = ChatTranscript.tag("task-id", in: note), let status = ChatTranscript.tag("status", in: note) else { return nil }
            let state: State
            switch status {
            case "completed": state = .done
            case "failed", "error": state = .failed
            case "running", "pending": return nil
            default: state = .stopped
            }
            func number(_ name: String) -> Int? { ChatTranscript.tag(name, in: note).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } }
            let ms = number("duration_ms"), tokens = number("subagent_tokens"), steps = number("tool_uses")
            let spent = ms == nil && tokens == nil ? nil : Spent(seconds: ms.map { Int((Double($0) / 1000).rounded()) }, tokens: tokens, steps: steps)
            // It came as a message of its own: this note isn't it.
            let answer = ChatTranscript.tag("result", in: note).flatMap { $0.contains("SubagentHandback") ? nil : AgentReport.words(json: $0) }
            return Ending(id: id, state: state, answer: answer, spent: spent)
        }
    }
}

/// One line of the list Claude keeps for itself while it works.
public struct TodoItem: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case waiting, doing, done

        init(_ status: String?) {
            switch status {
            case "completed": self = .done
            case "in_progress": self = .doing
            default: self = .waiting
            }
        }
    }

    public let id: String
    public var text: String
    /// How it reads while it's being done: "Running the tests".
    public var doing: String?
    public var state: State

    public init(id: String, text: String, doing: String? = nil, state: State = .waiting) {
        self.id = id
        self.text = text
        self.doing = doing
        self.state = state
    }
}

/// How freely Claude Code acts, as the line at the foot of its screen says.
public enum PermissionMode: String, CaseIterable, Sendable {
    case manual, acceptEdits, plan, auto, bypass, dontAsk

    private var words: String {
        switch self {
        case .manual: "manual mode on"
        case .acceptEdits: "accept edits on"
        case .plan: "plan mode on"
        case .auto: "auto mode on"
        case .bypass: "bypass permissions on"
        case .dontAsk: "don't ask on"
        }
    }

    /// Reads it from the last lines of the screen; nil when they don't say (a menu is open).
    public static func read(screen rows: [String]) -> PermissionMode? {
        let foot = rows.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.suffix(4).reversed()
        for row in foot {
            if let mode = allCases.first(where: { row.contains($0.words) }) { return mode }
        }
        // Before Claude Code named it, asking first was the mode with nothing said.
        return foot.contains { $0.hasPrefix("? for shortcuts") } ? .manual : nil
    }

    /// Whether one of Claude Code's own menus is open instead of its prompt ("Enter to confirm · Esc to exit",
    /// or "c to copy · f to fork · esc to close"):
    /// what's typed would choose from it.
    public static func menuIsOpen(screen rows: [String]) -> Bool {
        guard read(screen: rows) == nil else { return false }
        return rows.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.suffix(3)
            .contains { $0.range(of: #"(?i)\b(enter|esc) to (?!interrupt)[a-z]"#, options: .regularExpression) != nil }
    }
}
