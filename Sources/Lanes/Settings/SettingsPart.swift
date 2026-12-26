import SwiftUI
import LanesCore

/// The parts of Settings, in the order they're listed.
enum SettingsPart: String, CaseIterable, Identifiable {
    // Lanes
    case general, look, conversations, notifications, terminal, keyboard, privacy
    // Claude Code
    case claude, permissions, connections, plugins, instructions
    /// What the accounts share, or one account's own settings (`AppModel.settingsAccount`).
    case accounts
    /// Codex, Grok and Gemini.
    case agents

    var id: String { rawValue }
    static let lanes: [SettingsPart] = [.general, .look, .conversations, .notifications, .terminal, .keyboard, .privacy]
    static let claudeCode: [SettingsPart] = [.claude, .permissions, .connections, .plugins, .instructions]

    /// The other makers' agents.
    static let others: [SettingsPart] = [.agents]

    var name: String {
        switch self {
        case .general: "General"
        case .look: "Look"
        case .conversations: "Conversations"
        case .notifications: "Notifications"
        case .terminal: "Terminal"
        case .keyboard: "Keyboard"
        case .privacy: "Privacy and data"
        case .claude: "Model and behaviour"
        case .permissions: "Permissions"
        case .connections: "Connections"
        case .plugins: "Plugins and skills"
        case .instructions: "Instructions and memory"
        case .accounts: "Shared between accounts"
        case .agents: "Codex, Grok and Gemini"
        }
    }

    /// Under the part's name, on its page.
    var about: String {
        switch self {
        case .general: "How Lanes starts and stops, and the Claude Code it runs."
        case .look: "Light or dark, the colours, and the size of the words."
        case .conversations: "How they show, how long they stay, and how you find them again."
        case .notifications: "When Lanes tells you something while you're looking elsewhere."
        case .terminal: "The terminal under each chat with Claude, and your own."
        case .keyboard: "Every shortcut Lanes has. ⌘/ opens this list from anywhere."
        case .privacy: "What Lanes keeps, where it is, and what it never does."
        case .claude: "Which model, how hard it thinks, and how it answers."
        case .permissions: "What Claude may do without asking you."
        case .connections: "The tools and services Claude can use."
        case .plugins: "What's been added to Claude: plugins, skills, agents and commands."
        case .instructions: "What Claude is told every time, and what it remembers."
        case .agents: "Agents from other makers, working beside Claude in the same window."
        case .accounts: "One memory for all your accounts, so Claude knows the same things in each."
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .look: "circle.lefthalf.filled"
        case .conversations: "bubble.left"
        case .notifications: "bell"
        case .terminal: "terminal"
        case .keyboard: "keyboard"
        case .privacy: "lock"
        case .claude: "slider.horizontal.3"
        case .permissions: "hand.raised"
        case .connections: "point.3.connected.trianglepath.dotted"
        case .plugins: "puzzlepiece.extension"
        case .instructions: "text.book.closed"
        case .accounts: "person.2"
        case .agents: "square.on.square"
        }
    }
}
