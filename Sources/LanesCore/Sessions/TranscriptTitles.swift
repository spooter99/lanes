import Foundation

/// The names Claude Code saves in a conversation's file (`projects/<folder>/<id>.jsonl`), the
/// same ones its `/resume` list shows:
/// - `custom-title`: a name the person gave it (`/rename`, `--name`, or the Claude app's title);
/// - `ai-title`: the title Claude Code makes up itself from the conversation.
///
/// Only those records are read, and only the part of the file added since the last read, since
/// these files grow large (PLAN.md §4.9). Nothing else in the file is kept.
public struct TranscriptTitles: Equatable, Sendable {
    /// Distinct custom titles, oldest first (the last few).
    public private(set) var customTitles: [String] = []
    public private(set) var aiTitle: String?
    /// How far the file has been read: always the end of a complete line.
    public private(set) var offset: UInt64 = 0

    public init() {}

    /// The name to show: the newest custom title other than `defaultName` (the folder name an
    /// earlier Lanes passed as `--name`), else Claude Code's own title.
    public func best(ignoring defaultName: String?) -> String? {
        customTitles.last { $0 != defaultName } ?? aiTitle
    }

    /// Reads what was added to `file` since the last read. A file that shrank is read again.
    /// A last line still being written waits for the next read.
    public func updated(from file: URL) -> TranscriptTitles {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return self }
        defer { try? handle.close() }
        var result = self
        guard let size = try? handle.seekToEnd() else { return self }
        if size < result.offset { result = TranscriptTitles() }
        guard size > result.offset, (try? handle.seek(toOffset: result.offset)) != nil else { return result }

        var pending = Data()
        var consumed = result.offset
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            pending.append(chunk)
            var lineStart = pending.startIndex
            while let newline = pending[lineStart...].firstIndex(of: 0x0A) {
                result.consume(pending[lineStart..<newline])
                lineStart = pending.index(after: newline)
            }
            consumed += UInt64(lineStart - pending.startIndex)
            pending = Data(pending[lineStart...])
        }
        result.offset = consumed
        return result
    }

    private static let marker = Data("-title\"".utf8)

    mutating func consume(_ line: Data) {
        // Cheap test first: only "custom-title" and "ai-title" records are wanted.
        guard line.range(of: Self.marker) != nil,
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = object["type"] as? String else { return }
        switch type {
        case "custom-title":
            guard let title = Self.clean(object["customTitle"]) else { return }
            customTitles.removeAll { $0 == title }
            customTitles.append(title)
            if customTitles.count > 8 { customTitles.removeFirst(customTitles.count - 8) }
        case "ai-title":
            if let title = Self.clean(object["aiTitle"]) { aiTitle = title }
        default:
            break
        }
    }

    private static func clean(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(120))
    }
}

extension ClaudeSessionFiles {
    /// Where Claude Code keeps a conversation (`projects/<folder>/<id>.jsonl`), if it exists.
    public static func transcript(configFolder: URL, conversationId: String) -> URL? {
        guard !conversationId.isEmpty, !conversationId.contains("/"), conversationId != ".", conversationId != ".." else { return nil }
        let projects = configFolder.appendingPathComponent("projects", isDirectory: true)
        guard let folders = try? FileManager.default.contentsOfDirectory(atPath: projects.path) else { return nil }
        for folder in folders {
            let file = projects.appendingPathComponent(folder).appendingPathComponent("\(conversationId).jsonl")
            if FileManager.default.fileExists(atPath: file.path) { return file }
        }
        return nil
    }
}
