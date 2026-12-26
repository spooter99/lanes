import Foundation

/// What the agent that leads a project writes to one of its chats. It says first who's speaking: the chat's agent
/// mustn't take the words for the person's, and its program mustn't take them for a command. Claude Code runs a
/// message that begins with “!” in the shell without asking, and one that begins with “/” as its own command.
public enum LeadWords {
    private static let start = "From the agent that leads this project, not from the person:\n\n"

    public static func message(_ words: String) -> String { start + PromptText.quoted(words) }

    /// The words themselves. nil for a message that isn't one of these.
    public static func read(_ text: String) -> String? { text.hasPrefix(start) ? PromptText.unquoted(String(text.dropFirst(start.count))) : nil }

    /// Without the line that says who's speaking, for where the person takes the words over.
    public static func words(in text: String) -> String { read(text) ?? text }
}
