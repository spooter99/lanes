import Foundation

/// Finds a thing by what someone would call it. Every word typed must start a word of its name, or
/// of the other words it goes by.
public enum WordFinder {
    /// Higher is better; nil doesn't match. A match in the name counts for more.
    public static func score(_ query: String, name: String, words: String = "") -> Int? {
        let typed = split(query), name = split(name), others = split(words)
        guard !typed.isEmpty else { return nil }
        var total = 0
        for word in typed {
            guard let best = [score(word, in: name).map { $0 * 3 }, score(word, in: others)].compactMap({ $0 }).max() else { return nil }
            total += best
        }
        // Of two that match alike, the shorter name is the closer one.
        return total * 100 - name.count
    }

    private static func score(_ word: String, in words: [String]) -> Int? {
        if words.contains(word) { return 4 }
        if words.contains(where: { $0.hasPrefix(word) }) { return 3 }
        // "sleeping" finds "sleep".
        if words.contains(where: { $0.count > 3 && word.hasPrefix($0) }) { return 2 }
        return nil
    }

    private static func split(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { $0.isWhitespace || $0.isPunctuation }.map(String.init)
    }
}
