import Foundation

extension ProjectCopy {
    /// Files that were in the way, as they were when the agent was asked to put the project's and its own together.
    public struct Seen: Codable, Equatable, Sendable {
        /// nil for one that wasn't there.
        private struct Pair: Codable, Equatable { var project: String?, copy: String? }
        private var files: [String: Pair]
        public var paths: [String] { files.keys.sorted() }
        /// When that was.
        public private(set) var at: Date?

        public init(_ paths: [String], in project: String, copy root: String) {
            at = Date()
            files = Dictionary(uniqueKeysWithValues: Set(paths).map { ($0, Pair(project: Self.print(project + "/" + $0), copy: Self.print(root + "/" + $0))) })
        }

        /// The project still has the version the agent was shown, and the agent has changed its own since: that one has both in it.
        func isJoined(_ path: String, project sight: FileExchange.Sight?, copy root: String) -> Bool {
            files[path].map { $0.project == sight?.digest && $0.copy != Self.print(root + "/" + path) } ?? false
        }

        private static func print(_ path: String) -> String? { (try? FileExchange.Sight.of(path))?.digest }
    }

    /// The project's version of a file, for an agent to read. Of a link it's where that leads, and never what's there: that
    /// can be anything on this Mac.
    public static func version(of path: String, in project: String) -> Data? {
        let file = project + "/" + path
        guard Disk.isInside(path), Disk.obstacle(to: path, in: project) == nil else { return nil }
        switch Disk.look(file) {
        case .file: return FileManager.default.contents(atPath: file)
        case .link: return (try? FileManager.default.destinationOfSymbolicLink(atPath: file)).map { Data("A link to \($0)\n".utf8) }
        default: return nil
        }
    }

    /// A copy Claude Code made for a session Lanes started. From here on Lanes looks after it like the ones it
    /// makes: it knows what was kept of it, and can remove it when the person says so.
    public static func claim(at root: URL, project: URL, environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> ProjectCopy {
        let copy = try await existing(at: root, project: project, environment: environment)
        let place = try await copy.place(environment)
        guard CopyRecord.load(place.own) == nil else { return copy }
        try CopyRecord(copy: copy).save(in: place.own)
        // Claude Code may have a lock of its own on it already.
        _ = try await place.git.ask(["worktree", "lock", "--reason", lockReason, place.top])
        return copy
    }
}

extension ProjectCopy {
    /// What would be lost if this copy were removed now, in the words `remove` has for it. Commits on its own
    /// branch aren't: that branch stays.
    public static func losses(of copy: ProjectCopy, environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> [Loss] {
        let place = try await copy.place(environment), shot = try await Snapshot(of: place)
        let isKept = CopyRecord.load(place.own)?.kept == shot.tree, isThere = isKept ? false : try await copy.isThere(shot)
        return try await losses(at: place, shot, isKept: isKept || isThere)
    }
}
