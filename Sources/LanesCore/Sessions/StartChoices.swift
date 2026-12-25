import Foundation

/// What the person chose for one new session before its first message. Each goes to Claude Code as a
/// documented flag for that session alone; what isn't chosen stays as their settings say. A resumed
/// session keeps its model and mode by itself, so these are only for starting one.
public struct StartChoices: Equatable, Sendable {
    public var model: Model?
    public var effort: Effort?
    public var mode: PermissionMode?

    public init(model: Model? = nil, effort: Effort? = nil, mode: PermissionMode? = nil) {
        (self.model, self.effort, self.mode) = (model, effort, mode)
    }

    /// Claude Code's names for its latest models: each stands for the newest of its kind.
    public enum Model: String, CaseIterable, Sendable { case opus, sonnet, haiku, fable }

    public enum Effort: String, CaseIterable, Sendable { case low, medium, high, xhigh, max }

    public var arguments: [String] {
        (model.map { ["--model", $0.rawValue] } ?? []) + (effort.map { ["--effort", $0.rawValue] } ?? [])
            + (mode.map { ["--permission-mode", $0.flag] } ?? [])
    }
}

extension PermissionMode {
    /// Its name in Claude Code's flags and settings.
    public var flag: String {
        switch self {
        case .manual: "default"
        case .acceptEdits: "acceptEdits"
        case .plan: "plan"
        case .auto: "auto"
        case .bypass: "bypassPermissions"
        case .dontAsk: "dontAsk"
        }
    }

    public static func from(flag: String) -> PermissionMode? {
        flag == "manual" ? .manual : allCases.first { $0.flag == flag }
    }
}
