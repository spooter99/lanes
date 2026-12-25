import Foundation

/// The helper that owns a session's program, so it goes on while Lanes quits, crashes or updates
/// (Sources/lanes-keeper). Lanes only opens a window onto it.
public struct Keeper: Equatable, Sendable {
    /// The `lanes-keeper` program.
    public let program: String
    /// A private folder for its sockets and process ids.
    public let folder: URL

    public init(program: String, folder: URL) {
        self.program = program
        self.folder = folder
    }

    public func run(key: String, executable: String, arguments: [String]) -> [String] { ["run", folder.path, key, executable] + arguments }
    public func attach(key: String) -> [String] { ["attach", folder.path, key] }

    /// The kept program's process id, while it runs.
    public func pid(key: String) -> Int32? { Self.pid(folder: folder, key: key) }

    public static func pid(folder: URL, key: String) -> Int32? {
        guard let text = try? String(contentsOf: folder.appendingPathComponent("\(key).pid"), encoding: .utf8) else { return nil }
        let ids = text.split(whereSeparator: \.isWhitespace).compactMap { Int32($0) }
        // Both must be there: a file left by a power cut can name other programs by now.
        guard ids.count == 2, ids.allSatisfy({ $0 > 1 && kill($0, 0) == 0 }),
              ForegroundProgram.name(ids[1]) == "lanes-keeper" else { return nil }
        return ids[0]
    }

    /// Every session kept running now.
    public static func keys(in folder: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.filter { $0.hasSuffix(".pid") }.map { String($0.dropLast(4)) }.filter { pid(folder: folder, key: $0) != nil })
    }

    /// The keeper couldn't be reached (as opposed to its program's own exit code).
    public static let cantConnect: Int32 = 125
}
