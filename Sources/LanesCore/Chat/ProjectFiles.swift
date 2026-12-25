import Foundation

/// The files in a session's folder, for naming one with "@". Read once and kept for a short while;
/// it only looks at names, never inside a file.
public struct ProjectFiles: Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        /// From the session's folder: "src/cart.ts". A folder ends in "/".
        public let path: String
        public let isFolder: Bool
        public var id: String { path }
        public var name: String { (path as NSString).lastPathComponent }
        /// The folder it's in, or "" at the top.
        public var parent: String { (path as NSString).deletingLastPathComponent }
        fileprivate let letters: [UInt8]
        fileprivate let nameStart: Int

        init(path: String, isFolder: Bool) {
            self.path = isFolder ? path + "/" : path
            self.isFolder = isFolder
            letters = Array(path.lowercased().utf8)
            nameStart = (letters.lastIndex(of: UInt8(ascii: "/")) ?? -1) + 1
        }
    }

    public let entries: [Entry]

    /// Made by tools, or never worth naming.
    static let skipped: Set<String> = [
        ".git", "node_modules", "build", "dist", "out", "target", "vendor", "venv", "__pycache__", "Pods", "DerivedData", "Carthage", "bower_components", "coverage",
    ]
    /// Hidden folders people do edit files in. Others (.git, .build, .venv, .next…) are left out.
    static let hiddenShown: Set<String> = [".github", ".claude", ".vscode"]

    /// Reads the folder level by level, so files near the top are always there, and stops at a
    /// limit in very large ones. Only the top level of a home folder is read: going further would
    /// ask for the Mac's permission to see Documents, Desktop and the rest.
    public static func read(_ folder: URL, home: URL, limit: Int = 30_000, seconds: Double = 3) -> ProjectFiles {
        let root = ProjectKey.realPath(folder).path, homePath = ProjectKey.realPath(home).path
        let topOnly = root == "/" || homePath == root || homePath.hasPrefix(root + "/")
        let until = Date().addingTimeInterval(seconds)
        let fm = FileManager.default
        var found: [Entry] = []
        var level = [""]
        while !level.isEmpty, found.count < limit, Date() < until {
            var next: [String] = []
            for parent in level {
                guard found.count < limit, Date() < until, !Task.isCancelled else { break }
                let url = URL(fileURLWithPath: parent.isEmpty ? root : root + "/" + parent, isDirectory: true)
                let children = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
                // By name, the hidden ones last.
                let names = children.sorted { a, b in
                    let (first, second) = (a.lastPathComponent, b.lastPathComponent)
                    return first.hasPrefix(".") == second.hasPrefix(".") ? first.localizedStandardCompare(second) == .orderedAscending : second.hasPrefix(".")
                }
                for child in names {
                    let name = child.lastPathComponent
                    let isFolder = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                    if name == ".DS_Store" || (isFolder && (skipped.contains(name) || (name.hasPrefix(".") && !hiddenShown.contains(name)))) { continue }
                    let path = parent.isEmpty ? name : parent + "/" + name
                    found.append(Entry(path: path, isFolder: isFolder))
                    if isFolder, !topOnly { next.append(path) }
                }
            }
            level = next
        }
        return ProjectFiles(entries: found)
    }

    /// The best matches for what's typed after "@": the name first, then the rest of the path.
    public func matching(_ query: String, limit: Int = 8) -> [Entry] {
        let wanted = Array(query.lowercased().utf8)
        guard !wanted.isEmpty else { return Array(entries.prefix(limit)) }
        var best: [(score: Int, entry: Entry)] = []
        for entry in entries {
            guard let score = Self.score(wanted, entry) else { continue }
            if best.count == limit, let last = best.last, score <= last.score { continue }
            let place = best.firstIndex { $0.score < score } ?? best.count
            best.insert((score, entry), at: place)
            if best.count > limit { best.removeLast() }
        }
        return best.map(\.entry)
    }

    private static func score(_ wanted: [UInt8], _ entry: Entry) -> Int? {
        let letters = entry.letters
        // Shorter paths win between equals.
        let depth = letters.count / 4
        if let at = position(of: wanted, in: letters, from: entry.nameStart) {
            let whole = wanted.count == letters.count - entry.nameStart
            return (at == entry.nameStart ? 1_000 : startsWord(letters, at) ? 800 : 600) + (whole ? 100 : 0) - depth
        }
        if let at = position(of: wanted, in: letters, from: 0) { return (at == 0 || startsWord(letters, at) ? 500 : 400) - depth }
        // The letters in order, for typing in a hurry.
        guard wanted.count > 1 else { return nil }
        var at = 0, points = 200, last = -2
        for letter in wanted {
            while at < letters.count, letters[at] != letter { at += 1 }
            guard at < letters.count else { return nil }
            points += last == at - 1 || startsWord(letters, at) ? 8 : -6
            last = at
            at += 1
        }
        return points > 150 ? points - depth : nil
    }

    private static func startsWord(_ letters: [UInt8], _ at: Int) -> Bool {
        guard at > 0 else { return true }
        return [UInt8(ascii: "/"), UInt8(ascii: "."), UInt8(ascii: "-"), UInt8(ascii: "_"), UInt8(ascii: " ")].contains(letters[at - 1])
    }

    private static func position(of wanted: [UInt8], in letters: [UInt8], from start: Int) -> Int? {
        guard letters.count - start >= wanted.count else { return nil }
        for at in start...(letters.count - wanted.count) where letters[at] == wanted[0] {
            var i = 1
            while i < wanted.count, letters[at + i] == wanted[i] { i += 1 }
            if i == wanted.count { return at }
        }
        return nil
    }
}

/// Keeps each folder's list for a little while, so typing never waits for the disk.
public actor ProjectFilesCache {
    public static let shared = ProjectFilesCache()
    private var known: [String: (files: ProjectFiles, at: Date)] = [:]
    private var reading: [String: Task<ProjectFiles, Never>] = [:]

    public init() {}

    /// The best matches in a folder. A list older than `age` is still used while a new one is read.
    public func matching(_ query: String, in folder: URL, home: URL, limit: Int = 8, age: TimeInterval = 15) async -> [ProjectFiles.Entry] {
        let key = folder.path
        if known[key].map({ Date().timeIntervalSince($0.at) > age }) ?? true, reading[key] == nil {
            reading[key] = Task.detached(priority: .userInitiated) { ProjectFiles.read(folder, home: home) }
            Task { await finish(key) }
        }
        if let files = known[key]?.files { return files.matching(query, limit: limit) }
        guard let task = reading[key] else { return [] }
        return await task.value.matching(query, limit: limit)
    }

    private func finish(_ key: String) async {
        guard let task = reading[key] else { return }
        let files = await task.value
        known[key] = (files, Date())
        reading[key] = nil
        // A handful of folders is enough.
        if known.count > 6, let oldest = known.min(by: { $0.value.at < $1.value.at })?.key { known[oldest] = nil }
    }
}
