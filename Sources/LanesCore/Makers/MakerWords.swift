import Foundation

extension Maker {
    /// Its own command that carries on one of its conversations in a terminal, outside Lanes.
    public func resumeCommand(_ conversation: String) -> String {
        let id = ShellWord.quoted(conversation)
        return switch self {
        case .codex: "codex resume \(id)"
        case .claude, .grok, .google: "\(command) --resume \(id)"
        }
    }

    /// Its own command that brings it up to date.
    public var updateCommand: String { "\(command) update" }
}

/// One word for a shell, as it is or in quotes.
enum ShellWord {
    static func quoted(_ word: String) -> String {
        let plain = !word.isEmpty && word.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_./:@%+=".unicodeScalars.contains($0)) }
        return plain ? word : "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

extension MakerLimit {
    /// How much is left, from 0 to 100.
    public var left: Double { max(0, min(100, 100 - usedPercent)) }

    /// "38% left", "Used up".
    public var leftWords: String { left < 0.5 ? "Used up" : "\(Int(left.rounded()))% left" }
}

extension MakerCheck {
    /// The limit nearest its end.
    public var lowest: MakerLimit? { limits.min { $0.left < $1.left } }

    /// The program runs, but doesn't know the way in that apps use: it's from before it had one.
    public var isTooOld: Bool {
        guard let problem = problem?.lowercased() else { return false }
        return ["unrecognized subcommand", "unknown command", "unknown subcommand", "invalid subcommand"].contains { problem.contains($0) }
    }
}
