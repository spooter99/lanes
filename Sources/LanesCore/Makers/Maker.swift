import Foundation

/// Who makes the agent that works in a conversation. Lanes runs each maker's own program, signed in
/// by that program itself, and never reads its sign-in.
public enum Maker: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude, codex, grok, google

    public var id: String { rawValue }
    /// Every one but Claude, which runs in a terminal of its own.
    public static let others: [Maker] = [.codex, .grok, .google]

    /// What people call it, in the chat and in lists.
    public var name: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .grok: "Grok"
        case .google: "Gemini"
        }
    }

    public var company: String {
        switch self {
        case .claude: "Anthropic"
        case .codex: "OpenAI"
        case .grok: "xAI"
        case .google: "Google"
        }
    }

    /// Its program's own name.
    public var program: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .grok: "Grok Build"
        case .google: "Antigravity"
        }
    }

    /// The program's file.
    public var command: String {
        switch self {
        case .claude: "claude"
        case .codex: "codex"
        case .grok: "grok"
        case .google: "agy"
        }
    }

    /// The maker's own documented command that installs it.
    public var installCommand: String {
        switch self {
        case .claude: ClaudeLocator.installCommand
        case .codex: "npm install -g @openai/codex"
        case .grok: "curl -fsSL https://x.ai/cli/unified/install.sh | bash"
        case .google: "curl -fsSL https://antigravity.google/cli/install.sh | bash"
        }
    }

    /// Its own sign-in and sign-out, finished by the person in their browser.
    public var signInCommand: String { self == .claude ? "claude auth login" : "\(command) login" }
    public var signOutCommand: String { self == .claude ? "claude auth logout" : "\(command) logout" }

    /// Where its conversations are listed: a lane of its own, beside the Claude accounts. Fixed, since it's saved.
    public var lane: UUID? {
        switch self {
        case .claude: nil
        case .codex: UUID(uuidString: "C0DE0000-0000-4000-8000-000000000001")
        case .grok: UUID(uuidString: "C0DE0000-0000-4000-8000-000000000002")
        case .google: UUID(uuidString: "C0DE0000-0000-4000-8000-000000000003")
        }
    }

    public init?(lane: UUID) {
        guard let found = Self.others.first(where: { $0.lane == lane }) else { return nil }
        self = found
    }
}
