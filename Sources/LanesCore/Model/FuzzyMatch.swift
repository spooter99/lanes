import Foundation

/// How well something typed matches a name: every word must be there, in any order, by its
/// letters in sequence. Higher is better; nil doesn't match.
public enum FuzzyMatch {
    public static func score(_ query: String, in text: String) -> Int? {
        let words = fold(query).split(separator: " ")
        guard !words.isEmpty else { return 0 }
        let target = Array(fold(text))
        var total = 0
        for word in words {
            guard let score = score(Array(word), in: target) else { return nil }
            total += score
        }
        return total - target.count / 12
    }

    private static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    private static func score(_ word: [Character], in target: [Character]) -> Int? {
        func startsWord(_ i: Int) -> Bool { i == 0 || !(target[i - 1].isLetter || target[i - 1].isNumber) }
        // The word as it is, best at the start of a word.
        var best: Int?
        if word.count <= target.count {
            for i in 0...(target.count - word.count) where target[i..<(i + word.count)].elementsEqual(word) {
                best = max(best ?? 0, (startsWord(i) ? 100 : 60) + word.count)
            }
        }
        if let best { return best }
        // Its letters in order, for initials and typing in a hurry. Short words only as initials.
        var i = 0, points = 10, last = -2
        for letter in word {
            while i < target.count, target[i] != letter { i += 1 }
            guard i < target.count else { return nil }
            let good = startsWord(i) || last == i - 1
            if !good, word.count < 3 { return nil }
            points += good ? 4 : -2
            last = i
            i += 1
        }
        return points > 0 ? points : nil
    }
}
