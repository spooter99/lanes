import Foundation

/// A chat in a few lines, as the project's agent reads it.
public struct ChatDigest: Equatable, Sendable {
    public var id: String
    public var title: String
    /// "Codex (big, high)".
    public var agent: String
    /// "working for 4m", "done", "waits for the person".
    public var state: String
    /// What it asks.
    public var asks: String?
    public var lastWords: String?
    public var changes: [FileChange]
    /// Where it works: its files are named from there.
    public var folder: String
    /// What became of its work, when it has a copy of the project or couldn't get one.
    public var work: ChatWork?

    public init(id: String, title: String, agent: String, state: String, asks: String? = nil, lastWords: String? = nil, changes: [FileChange] = [], folder: String, work: ChatWork? = nil) {
        (self.id, self.title, self.agent, self.state, self.asks) = (id, title, agent, state, asks)
        (self.lastWords, self.changes, self.folder, self.work) = (lastWords, changes, folder, work)
    }

    public var text: String {
        var out = ["[\(id)] \(title)", "\(agent), \(state)"]
        if let asks { out.append("Asks: \(Self.oneLine(asks, 300))") }
        if let lastWords { out.append("Last words: \(Self.oneLine(lastWords, 500))") }
        if let counted = changes.counted {
            let names = changes.prefix(12).map { ShortPath.short($0.path, in: folder) + ($0.isNew ? " (new)" : "") }
            out.append("\(counted): " + names.joined(separator: ", ") + (changes.count > 12 ? " and \(changes.count - 12) more" : ""))
        }
        if let work { out.append(work.forAgent) }
        return out.joined(separator: "\n  ")
    }

    static func oneLine(_ text: String, _ most: Int) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > most ? line.prefix(most) + "…" : line
    }
}

/// What was said in a chat, for the project's agent.
public enum ChatReading {
    public static let mostReply = 16_000, mostWhole = 32_000

    /// The last thing its agent said, and what ended the turn if that wasn't the reply.
    public static func lastReply(_ items: [ChatItem]) -> String? {
        let recent = items.reversed()
        var ending: String?
        for item in recent {
            switch item.body {
            case .text(let text): return cut(text, mostReply) + (ending.map { "\n\n[\($0)]" } ?? "")
            case .note(.error(let words)): ending = ending ?? "Then: " + words
            case .note(.interrupted): ending = ending ?? "It was stopped after that."
            case .user: return ending.map { "[\($0)]" }
            default: continue
            }
        }
        return ending.map { "[\($0)]" }
    }

    /// Everything said, each step in a line, without the middle when it's long.
    public static func everything(_ items: [ChatItem], room: Int = mostWhole) -> String { Handover.told(items[...], room: room) }

    static func cut(_ text: String, _ most: Int) -> String {
        guard text.count > most else { return text }
        return text.prefix(most * 2 / 3) + "\n[…]\n" + text.suffix(most / 3)
    }

    /// Names a chat's last words, to know them again.
    public static func mark(_ items: [ChatItem]) -> String? {
        items.last { if case .text = $0.body { true } else if case .note = $0.body { true } else { false } }?.id
    }

    /// How a turn that's over ended, when its last words say more than "done".
    public static func ending(_ items: [ChatItem]) -> ReportBook.State {
        for item in items.reversed() {
            switch item.body {
            case .note(.error(let words)): return isLimit(words) ? .limit(words) : .failed(words)
            case .note(.interrupted): return .stopped
            case .text, .user: return .done
            default: continue
            }
        }
        return .done
    }

    /// "You've hit your weekly limit · resets Mon 12:00am", as Claude Code says it.
    static func isLimit(_ words: String) -> Bool {
        words.range(of: #"(hit|reached) your .*(limit|budget)|limit reached"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
