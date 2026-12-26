import Foundation

/// A file that went from one to the other in a conversation.
public struct PassedFile: Equatable, Identifiable, Sendable {
    public var path: String
    public var date: Date?
    /// The person added it to a message; otherwise the agent sent it.
    public var fromPerson: Bool
    public var id: String { (fromPerson ? "to " : "from ") + path }
    public var name: String { (path as NSString).lastPathComponent }

    public init(path: String, date: Date? = nil, fromPerson: Bool) { (self.path, self.date, self.fromPerson) = (path, date, fromPerson) }

    /// The latest first, each once.
    public static func all(in items: [ChatItem]) -> [PassedFile] {
        var out: [PassedFile] = [], seen = Set<String>()
        func add(_ path: String, _ date: Date?, _ fromPerson: Bool) {
            // "@notes" in a message can be words too: only whole paths are files.
            guard path.hasPrefix("/") else { return }
            let file = PassedFile(path: path, date: date, fromPerson: fromPerson)
            if seen.insert(file.id).inserted { out.append(file) }
        }
        for item in items.reversed() {
            switch item.body {
            case .user(let text, _): for path in MessageFiles.split(text).files.reversed() { add(path, item.date, true) }
            case .tool(let call) where call.kind == .sent && call.state == .done: for file in call.files.reversed() { add(file.path, item.date, false) }
            default: continue
            }
        }
        return out
    }
}
