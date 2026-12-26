import Foundation

/// Claude Code's own few words with its status ("approve Bash: npm test", "trust this folder",
/// "fixed the total; 12 tests pass"), as Lanes says them.
public enum StatusWords {
    /// What it's waiting for: "Run npm test".
    public static func asks(_ message: String) -> String {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased() == "trust this folder" { return "Do you trust this folder?" }
        guard let match = text.wholeMatch(of: #/approve ([A-Za-z0-9_\-]+)(?:: ?(.+))?/#.dotMatchesNewlines()) else { return sentence(text) }
        let tool = String(match.1), what = match.2.map { $0.split(whereSeparator: \.isNewline).first.map(String.init) ?? "" } ?? ""
        let verb = switch tool {
        case "Bash", "PowerShell", "Monitor": "Run"
        case "Edit", "MultiEdit", "NotebookEdit": "Change"
        case "Write": "Write"
        case "Read": "Read"
        case "WebFetch": "Open"
        case "WebSearch": "Search the web for"
        case "ExitPlanMode": "Start on its plan"
        case _ where tool.hasPrefix(LeadTools.prefix): LeadTools.asks(String(tool.dropFirst(LeadTools.prefix.count)))
        default: tool.hasPrefix("mcp__") ? "Use " + ToolWords.call(tool, [:]).title : "Use \(tool)"
        }
        return what.isEmpty ? (verb == "Run" ? "Run a command" : verb) : "\(verb) \(what)"
    }

    /// What it did: "Fixed the total; 12 tests pass".
    public static func sentence(_ message: String) -> String {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
