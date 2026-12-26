import Foundation

/// "@codex check the tests": a message for another agent, beside the one that has the conversation.
public enum Mention {
    /// The agent named at the start of a message, and what's said to it. nil when it names none, or says nothing.
    public static func read(_ text: String) -> (maker: Maker, words: String)? {
        begins(text).flatMap { maker, rest in
            let words = rest.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: isBetween)
            return words.isEmpty ? nil : (maker, String(words))
        }
    }

    /// The agent a message is being written to, from "@codex " on.
    public static func begun(_ text: String) -> Maker? { begins(text)?.maker }

    private static func isBetween(_ mark: Character) -> Bool { mark.isWhitespace || ",:،".contains(mark) }

    private static func begins(_ text: String) -> (maker: Maker, rest: Substring)? {
        let trimmed = text.drop(while: \.isWhitespace)
        guard trimmed.hasPrefix("@") else { return nil }
        let name = trimmed.dropFirst().prefix { $0.isLetter }, rest = trimmed.dropFirst(name.count + 1)
        guard let maker = maker(named: name.lowercased()), rest.first.map(isBetween) == true else { return nil }
        return (maker, rest)
    }

    public static func maker(named name: String) -> Maker? {
        name == "google" || name == "antigravity" ? .google : name == "gpt" || name == "openai" ? .codex : Maker.allCases.first { $0.name.lowercased() == name }
    }

    /// The agents whose names begin like this, for the list that opens with "@".
    public static func matching(_ start: String, in makers: [Maker]) -> [Maker] { makers.filter { $0.name.lowercased().hasPrefix(start.lowercased()) } }
}
