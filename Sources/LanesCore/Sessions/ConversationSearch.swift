import Foundation
import SQLite3

/// Finds what was said in saved conversations. The words of each message are kept in an index on
/// this Mac (SQLite's own full-text search, readable only by the person), made only once they turn
/// search on, and deleted when they turn it off. Tool output and pictures aren't in it.
public final class ConversationSearch: @unchecked Sendable {
    public struct Hit: Equatable, Sendable {
        public let conversation: String
        /// The words around the match; matches sit between « and ».
        public let excerpt: String
        public let byPerson: Bool
    }

    private var db: OpaquePointer?
    private let lock = NSLock()
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init?(file: URL) {
        try? AppPaths.ensurePrivateDirectory(file.deletingLastPathComponent())
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let setup = """
        PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;
        CREATE TABLE IF NOT EXISTS seen(conversation TEXT PRIMARY KEY, date REAL, size INTEGER);
        CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5(conversation UNINDEXED, person UNINDEXED, text, tokenize='unicode61 remove_diacritics 2');
        """
        guard sqlite3_exec(db, setup, nil, nil, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
    }

    deinit { sqlite3_close(db) }

    /// The index, and what SQLite keeps beside it.
    private static func files(_ file: URL) -> [String] { ["", "-wal", "-shm"].map { file.path + $0 } }

    public static func remove(_ file: URL) {
        for path in files(file) { try? FileManager.default.removeItem(atPath: path) }
    }

    /// The room it takes on disk, in bytes; 0 when there's none.
    public static func size(_ file: URL) -> Int {
        files(file).reduce(0) { $0 + (((try? FileManager.default.attributesOfItem(atPath: $1))?[.size] as? Int) ?? 0) }
    }

    /// Brings the index up to date with these conversations, newest first. Returns how many were
    /// read. `shouldStop` is asked between conversations; `reading` gives what was said in a file,
    /// Claude Code's own unless it's another kind (`ChatLog`).
    @discardableResult
    public func update(_ conversations: [(entry: ConversationHistory.Entry, file: URL)], shouldStop: () -> Bool = { false },
                       reading: (URL) -> [ChatItem] = { ChatTranscript().updated(from: $0).items }) -> Int {
        var read = 0
        for (entry, file) in conversations.sorted(by: { $0.entry.lastUsed > $1.entry.lastUsed }) {
            if shouldStop() { break }
            if isCurrent(entry) { continue }
            let items = autoreleasepool { reading(file) }
            store(entry, items)
            read += 1
        }
        return read
    }

    private func isCurrent(_ entry: ConversationHistory.Entry) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return query("SELECT 1 FROM seen WHERE conversation=? AND date=? AND size=?", [entry.id, entry.lastUsed.timeIntervalSince1970, entry.size]) { _ in }  > 0
    }

    private func store(_ entry: ConversationHistory.Entry, _ items: [ChatItem]) {
        lock.lock(); defer { lock.unlock() }
        sqlite3_exec(db, "BEGIN", nil, nil, nil)
        query("DELETE FROM words WHERE conversation=?", [entry.id]) { _ in }
        for item in items {
            switch item.body {
            // One that handed the conversation over has the whole of it in front: only what the person said counts.
            case .user(let text, _) where !text.isEmpty: query("INSERT INTO words VALUES(?,1,?)", [entry.id, String(LeadWords.words(in: Handover.words(in: text)).prefix(20_000))]) { _ in }
            case .text(let text): query("INSERT INTO words VALUES(?,0,?)", [entry.id, String(text.prefix(20_000))]) { _ in }
            default: break
            }
        }
        query("INSERT OR REPLACE INTO seen VALUES(?,?,?)", [entry.id, entry.lastUsed.timeIntervalSince1970, entry.size]) { _ in }
        sqlite3_exec(db, "COMMIT", nil, nil, nil)
    }

    /// The best match in each conversation. Every word must be there; the last may be half typed.
    public func search(_ text: String, limit: Int = 40) -> [Hit] {
        let words = text.split { !$0.isLetter && !$0.isNumber }.map { "\"\($0)\"" }
        guard !words.isEmpty else { return [] }
        lock.lock(); defer { lock.unlock() }
        var hits: [Hit] = [], seen = Set<String>()
        query("SELECT conversation, person, snippet(words, 2, '«', '»', '…', 14) FROM words WHERE words MATCH ? ORDER BY rank LIMIT ?", [words.joined(separator: " ") + "*", limit * 6]) { row in
            let id = String(cString: sqlite3_column_text(row, 0))
            guard hits.count < limit, seen.insert(id).inserted else { return }
            let excerpt = String(cString: sqlite3_column_text(row, 2)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            hits.append(Hit(conversation: id, excerpt: excerpt, byPerson: sqlite3_column_int(row, 1) == 1))
        }
        return hits
    }

    /// Runs one statement; `each` gets every row. Returns the number of rows.
    @discardableResult
    private func query(_ sql: String, _ values: [Any], each: (OpaquePointer?) -> Void) -> Int {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            let at = Int32(index + 1)
            switch value {
            case let text as String: sqlite3_bind_text(statement, at, text, -1, Self.transient)
            case let number as Int: sqlite3_bind_int64(statement, at, Int64(number))
            case let number as Double: sqlite3_bind_double(statement, at, number)
            default: sqlite3_bind_null(statement, at)
            }
        }
        var rows = 0
        while sqlite3_step(statement) == SQLITE_ROW { rows += 1; each(statement) }
        return rows
    }
}
