import Foundation

/// A piece of what Codex says, read without trusting its shape: other versions leave things out and add others.
struct CodexJSON: @unchecked Sendable {
    let fields: [String: Any]

    init(_ fields: [String: Any]) { self.fields = fields }

    init?(line: Data) {
        guard let read = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        fields = read
    }

    func text(_ key: String) -> String? { (fields[key] as? String)?.own }
    /// None that's out of all proportion: sums with it would end Lanes.
    func number(_ key: String) -> Double? { (fields[key] as? NSNumber).map(\.doubleValue).flatMap { abs($0) < 1e15 ? $0 : nil } }
    func whole(_ key: String) -> Int? { number(key).map { Int($0) } }
    func flag(_ key: String) -> Bool? { fields[key] as? Bool }
    func object(_ key: String) -> CodexJSON? { (fields[key] as? [String: Any]).map(CodexJSON.init) }
    func list(_ key: String) -> [CodexJSON] { (fields[key] as? [[String: Any]] ?? []).map(CodexJSON.init) }
    func texts(_ key: String) -> [String] { (fields[key] as? [Any] ?? []).compactMap { ($0 as? String)?.own } }
    /// Seconds since 1970, as Codex gives most of its times.
    func date(_ key: String) -> Date? { number(key).map { Date(timeIntervalSince1970: $0) } }
    func dateMs(_ key: String) -> Date? { number(key).map { Date(timeIntervalSince1970: $0 / 1000) } }

    /// For people: "q: 1001" on a line of its own for each.
    var lines: String {
        fields.keys.sorted().map { "\($0): \(Self.plain(fields[$0]!))" }.joined(separator: "\n")
    }

    static func plain(_ value: Any) -> String {
        if let text = value as? String { return text }
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
