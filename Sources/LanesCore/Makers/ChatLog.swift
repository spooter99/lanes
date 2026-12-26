import Foundation

/// A chat that isn't only Claude's, as Lanes keeps it: one line for each item as it was at that moment.
/// A later line with the same id takes the earlier one's place, so saving never rewrites the file.
/// (Claude's own part, while Claude has the conversation, stays in Claude Code's file.)
public struct ChatLog: Sendable {
    public let file: URL

    public init(file: URL) { self.file = file }

    private struct Line: Codable {
        var item: ChatItem?
        /// The id of one that was taken back.
        var gone: String?
    }

    public func load() -> [ChatItem] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var items: [ChatItem] = [], places: [String: Int] = [:]
        for line in data.split(separator: UInt8(ascii: "\n")) {
            // A line cut short by a crash, or from a newer Lanes: the rest still reads.
            guard let line = try? decoder.decode(Line.self, from: Data(line)) else { continue }
            if let place = line.gone.flatMap({ places.removeValue(forKey: $0) }) {
                items.remove(at: place)
                for (id, other) in places where other > place { places[id] = other - 1 }
            }
            guard let item = line.item else { continue }
            if let place = places[item.id] { items[place] = item } else { places[item.id] = items.count; items.append(item) }
        }
        return items
    }

    public func append(_ items: [ChatItem], without gone: [String] = []) throws {
        guard !items.isEmpty || !gone.isEmpty else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = .withoutEscapingSlashes
        var data = Data()
        for line in gone.map({ Line(gone: $0) }) + items.map({ Line(item: $0) }) { data += try encoder.encode(line); data.append(UInt8(ascii: "\n")) }
        try AppPaths.ensurePrivateDirectory(file.deletingLastPathComponent())
        let descriptor = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        // After a line cut short by a crash, the next one starts afresh.
        if let end = try? handle.seekToEnd(), end > 0, let last = try? Self.lastByte(of: file, at: end), last != UInt8(ascii: "\n") { data.insert(UInt8(ascii: "\n"), at: 0) }
        try handle.write(contentsOf: data)
    }

    private static func lastByte(of file: URL, at end: UInt64) throws -> UInt8? {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try handle.seek(toOffset: end - 1)
        return try handle.read(upToCount: 1)?.first
    }

    public func remove() { try? FileManager.default.removeItem(at: file) }
}
