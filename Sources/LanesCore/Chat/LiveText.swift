import Foundation

/// What Claude is writing now. Claude Code hands its text over as it's displayed (the documented
/// `MessageDisplay` hook), and `lanes-live-text` keeps the message under way in a file of its own.
public struct LiveText: Equatable, Sendable {
    public var id: String
    public var text: String
    /// The message is complete.
    public var isFinal: Bool

    /// The first Claude Code with the hook.
    public static let since = ClaudeVersion(2, 1, 152)

    public init(id: String, text: String, isFinal: Bool) {
        self.id = id
        self.text = text
        self.isFinal = isFinal
    }

    /// The newest message in the file, its pieces in order. A half-written last line is left for the next look.
    public static func read(_ data: Data) -> LiveText? {
        var id: String?, pieces: [Int: String] = [:], final = false
        for line in data.split(separator: 0x0A) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let message = o["message_id"] as? String, let index = o["index"] as? Int else { continue }
            if message != id { id = message; pieces = [:]; final = false }
            pieces[index] = o["delta"] as? String ?? ""
            if o["final"] as? Bool == true { final = true }
        }
        guard let id else { return nil }
        let text = pieces.sorted { $0.key < $1.key }.map(\.value).joined()
        return LiveText(id: id, text: text.trimmingCharacters(in: .whitespacesAndNewlines), isFinal: final)
    }

    /// Whether `saved`, from the conversation's file, is this message.
    public func isSame(as saved: String) -> Bool {
        func key(_ s: String) -> String { String(s.filter { !$0.isWhitespace }) }
        let mine = key(text)
        return !mine.isEmpty && key(saved).hasPrefix(mine)
    }

    /// The first `count` characters, ending at a word, with marks that are still open closed: "**Pay n" reads "**Pay**".
    public static func upTo(_ count: Int, of text: String) -> String {
        guard let end = text.index(text.startIndex, offsetBy: max(0, count), limitedBy: text.endIndex), end < text.endIndex else { return text }
        guard let space = text[..<end].lastIndex(where: \.isWhitespace) else { return "" }
        let part = String(text[..<space])
        // Inside a block of code every mark is just a character.
        if part.fences % 2 == 1 { return part }
        let start = part.lastIndex(where: \.isNewline).map { part.index(after: $0) } ?? part.startIndex
        var line = String(part[start...])
        // A link shows once it's whole.
        if let open = line.lastIndex(of: "["), line[open...].range(of: #"^\[[^\]]*\]\([^)]*\)"#, options: .regularExpression) == nil,
           line[open...].range(of: #"^\[[ xX]\]"#, options: .regularExpression) == nil { line = String(line[..<open]) }
        while line.last?.isWhitespace == true { line.removeLast() }
        if line.filter({ $0 == "`" }).count % 2 == 1 { line += "`" }
        if line.components(separatedBy: "**").count % 2 == 0 { line = line.hasSuffix("**") ? String(line.dropLast(2)) : line + "**" }
        return String(part[..<start]) + line
    }

    /// How often more of it shows, in seconds, while that's little work.
    public static let tick = 0.06

    /// How long some words stay before the next ones: longer where drawing them is much work (a very long chat, four
    /// side by side, a slow Mac), so that it never takes more than about a fifth of a core. `work` is what they took.
    public static func rest(after work: Double, isSaving: Bool) -> Double { min(0.25, max(isSaving ? tick * 2 : tick, work * 5)) }

    /// How many more characters to show after that long: a steady pace, faster the further behind.
    public static func pace(behind: Int, isFinal: Bool, after rest: Double = tick) -> Int {
        let ticks = rest / tick
        return max(Int(5 * ticks), Int(Double(behind) * (1 - pow(isFinal ? 6 / 7 : 15 / 16, ticks))))
    }
}
