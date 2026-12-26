import Foundation

/// What was written to a conversation and not sent.
public struct Draft: Codable, Equatable, Sendable {
    public var text: String
    /// Paths of the files going with it.
    public var files: [String]
    public var comments: [LineComment]
    public var isEmpty: Bool { text.isEmpty && files.isEmpty && comments.isEmpty }

    public init(text: String = "", files: [String] = [], comments: [LineComment] = []) {
        self.text = text
        self.files = files
        self.comments = comments
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        text = (try? values.decode(String.self, forKey: .text)) ?? ""
        files = (try? values.decode([String].self, forKey: .files)) ?? []
        comments = (try? values.decode([LineComment].self, forKey: .comments)) ?? []
    }
}

/// Everything written and not sent (`drafts.json`), so quitting loses none of it. It holds the
/// person's own words: it's private, and never part of the daily copies or a problem report.
public struct DraftBook: Codable, Equatable, Sendable {
    /// The New session page's.
    public var start = Draft()
    /// By the conversation's id in Lanes.
    private var conversations: [String: Draft] = [:]
    /// The same: what was sent, and isn't in the conversation yet as far as anyone has seen. A program that ends before it
    /// comes to a message forgets it, and so would Lanes.
    private var sent: [String: [Sent]] = [:]

    public struct Sent: Codable, Equatable, Sendable {
        public var text: String, date: Date
        public init(text: String, date: Date) { (self.text, self.date) = (text, date) }
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        start = (try? values.decode(Draft.self, forKey: .start)) ?? Draft()
        conversations = (try? values.decode([String: Draft].self, forKey: .conversations)) ?? [:]
        sent = (try? values.decode([String: [Sent]].self, forKey: .sent)) ?? [:]
    }

    /// Setting an empty one takes it out.
    public subscript(id: UUID) -> Draft {
        get { conversations[id.uuidString] ?? Draft() }
        set { conversations[id.uuidString] = newValue.isEmpty ? nil : newValue }
    }

    public subscript(sent id: UUID) -> [Sent] {
        get { sent[id.uuidString] ?? [] }
        set { sent[id.uuidString] = newValue.isEmpty ? nil : newValue }
    }

    public var allSent: [UUID: [Sent]] { Dictionary(sent.compactMap { id, all in UUID(uuidString: id).map { ($0, all) } }) { first, _ in first } }

    public var isEmpty: Bool { start.isEmpty && conversations.isEmpty && sent.isEmpty }

    /// Only those conversations' drafts, without the New session page's.
    public func only(_ belongs: (UUID) -> Bool) -> DraftBook {
        var book = DraftBook()
        book.conversations = conversations.filter { UUID(uuidString: $0.key).map(belongs) == true }
        return book
    }

    /// Adds what's missing from another book.
    public mutating func complete(from other: DraftBook) { conversations.merge(other.conversations) { mine, _ in mine } }

    /// Leaves out every conversation but these.
    public mutating func keepOnly(_ ids: some Sequence<UUID>) {
        guard !conversations.isEmpty || !sent.isEmpty else { return }
        let known = Set(ids.map(\.uuidString))
        conversations = conversations.filter { known.contains($0.key) }
        sent = sent.filter { known.contains($0.key) }
    }

    /// One that can't be read is moved aside, as Lanes' other files are.
    public static func load(_ file: URL) -> DraftBook {
        guard let data = try? Data(contentsOf: file) else { return DraftBook() }
        guard let book = try? JSONDecoder().decode(DraftBook.self, from: data) else {
            _ = SetAside.move(file)
            return DraftBook()
        }
        return book
    }

    /// With nothing in it, there's no file.
    public func save(to file: URL) throws {
        guard !isEmpty else {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        try AppPaths.ensurePrivateDirectory(file.deletingLastPathComponent())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try PrivateFile.write(encoder.encode(self), to: file)
    }
}
