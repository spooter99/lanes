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

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        start = (try? values.decode(Draft.self, forKey: .start)) ?? Draft()
        conversations = (try? values.decode([String: Draft].self, forKey: .conversations)) ?? [:]
    }

    /// Setting an empty one takes it out.
    public subscript(id: UUID) -> Draft {
        get { conversations[id.uuidString] ?? Draft() }
        set { conversations[id.uuidString] = newValue.isEmpty ? nil : newValue }
    }

    public var isEmpty: Bool { start.isEmpty && conversations.isEmpty }

    /// Leaves out every conversation but these.
    public mutating func keepOnly(_ ids: some Sequence<UUID>) {
        guard !conversations.isEmpty else { return }
        let known = Set(ids.map(\.uuidString))
        conversations = conversations.filter { known.contains($0.key) }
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
