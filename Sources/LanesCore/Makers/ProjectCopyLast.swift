import Foundation

/// What a copy's files were when its result was last brought into a project. The agent goes on from there, and so
/// does the person: this is how what each did since is told apart, so the result can be brought again.
///
/// It's in the copy's own part of the project's git folder, one for each checkout it was brought into, and goes when
/// the copy does. The files that git has in no commit are there too.
struct LastKept: Codable {
    /// A file as it was brought, and as it was where the copy began. Its mode is "000000" when it wasn't there.
    struct File: Codable, Equatable { var path: String, mode: String, name: String, startMode: String, start: String }

    /// What one `keep` changed here, and `undo` has to change back. Kept beside the files from before.
    struct Turn: Codable {
        var list: String, id: UUID, paths: [String], before: [File], after: [File]

        /// Undoing leaves out the files the person had put back already, and undoing that brings back only the others.
        func reversed(for paths: [String]) -> Turn {
            let wanted = Set(paths.map(\.bytes))
            return Turn(list: list, id: id, paths: paths, before: after.filter { wanted.contains($0.path.bytes) }, after: before.filter { wanted.contains($0.path.bytes) })
        }

        static func load(_ store: String) -> Turn? { FileManager.default.contents(atPath: store + "/turn.json").flatMap { try? JSONDecoder().decode(Turn.self, from: $0) } }
        func save(in store: String) throws { try PrivateFile.write(JSONEncoder().encode(self), to: URL(fileURLWithPath: store + "/turn.json")) }
    }

    /// Another copy can get the same name later. This one's list is only this one's.
    private(set) var id = UUID()
    private(set) var files: [File] = []

    private static func folder(_ copy: GitPlace) -> String { copy.own + "/lanes-kept" }
    static func objects(_ copy: GitPlace) -> String { folder(copy) + "/objects" }
    static func list(_ copy: GitPlace, in project: GitPlace) -> String { folder(copy) + (project.isLinked ? "/worktree-" + (project.own as NSString).lastPathComponent : "/main") + ".json" }

    static func load(_ list: String) -> LastKept? { FileManager.default.contents(atPath: list).flatMap { try? JSONDecoder().decode(LastKept.self, from: $0) } }

    func save(_ list: String) throws {
        // Anything that works in the copy could have put a link to somewhere else in its place.
        guard [.nothing, .folder].contains(Disk.look((list as NSString).deletingLastPathComponent)) else { throw Disk.error(ELOOP) }
        try FileManager.default.createDirectory(atPath: (list as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try PrivateFile.write(JSONEncoder().encode(self), to: URL(fileURLWithPath: list))
    }

    /// What changed since the copy began, with the files that did when it was last brought and are now as they were in the beginning.
    func adding(to changes: [TreeDiff.Entry]) -> [TreeDiff.Entry] {
        let there = Set(changes.map(\.path.bytes))
        return changes + files.filter { !there.contains($0.path.bytes) }.map { .init(path: $0.path, from: nil, status: "M", oldMode: $0.startMode, newMode: $0.startMode, old: $0.start, new: $0.start) }
    }

    /// The copy's result is in the project now.
    /// - Parameter paths: the files that were changed there for it.
    mutating func take(_ changes: [TreeDiff.Entry], paths: [String], list: String) -> Turn {
        let before = files, wanted = Set(paths.map(\.bytes))
        files = changes.filter { $0.old != $0.new || $0.oldMode != $0.newMode }.map { File(path: $0.path, mode: $0.newMode, name: $0.new, startMode: $0.oldMode, start: $0.old) }
        return Turn(list: list, id: id, paths: paths, before: before.filter { wanted.contains($0.path.bytes) }, after: files.filter { wanted.contains($0.path.bytes) })
    }

    /// The files of a `keep` are as they were before it.
    static func goBack(_ turn: Turn) {
        guard var last = load(turn.list), last.id == turn.id else { return }
        let gone = Set(turn.paths.map(\.bytes))
        last.files = last.files.filter { !gone.contains($0.path.bytes) } + turn.before
        try? last.save(turn.list)
    }
}

extension Snapshot {
    /// Keeps the text of files that are in no commit, to join the next result with. A text longer than this nobody joins.
    func shelve(_ changes: [TreeDiff.Entry]) {
        guard let mine = git.environment["GIT_OBJECT_DIRECTORY"] else { return }
        let shelf = LastKept.objects(place)
        guard [.nothing, .folder].contains(Disk.look((shelf as NSString).deletingLastPathComponent)), [.nothing, .folder].contains(Disk.look(shelf)) else { return }
        for change in changes where change.newMode.hasPrefix("100") {
            let name = "/" + change.new.prefix(2) + "/" + change.new.dropFirst(2)
            guard case .file(let print) = Disk.look(mine + name), print.size < 8 << 20, Disk.look(shelf + name) == .nothing else { continue }
            let part = shelf + name + ".part"
            unlink(part)
            guard (try? Disk.makeWay(to: part)) != nil, (try? Disk.copy(mine + name, to: part)) != nil else { continue }
            rename(part, shelf + name)
        }
    }
}
