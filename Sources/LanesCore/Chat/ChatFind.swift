import Foundation

/// ⌘F in a chat: which entries say something.
public enum ChatFind {
    /// The ids of the entries with these words in them, in order. Capitals and accents don't matter.
    public static func entries(_ entries: [ChatEntry], with words: String) -> [String] {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return [] }
        return entries.filter { entry in
            texts(entry).contains { $0.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }.map(\.id)
    }

    /// What an entry shows without opening it.
    private static func texts(_ entry: ChatEntry) -> [String] {
        switch entry {
        case .artifact(_, let link): return [link.title]
        case .steps(_, let items): return items.flatMap(texts)
        case .message(let item): return texts(item)
        }
    }

    private static func texts(_ item: ChatItem) -> [String] {
        switch item.body {
        case .user(let text, _), .text(let text), .note(.error(let text)): return [text]
        case .command(let name, let output): return [name, output]
        // Claude's own list shows above the writing box, and its housekeeping nowhere.
        case .tool(let call) where call.isQuiet: return []
        case .tool(let call): return [call.title, call.words, call.chip, call.path].compactMap { $0 } + call.questions.flatMap { [$0.text] + $0.options }
        case .thinking, .note: return []
        }
    }
}
