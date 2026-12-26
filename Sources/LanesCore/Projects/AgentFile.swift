import Darwin
import Foundation

/// Putting a file with a project's files, for an agent that asks for it.
public enum AgentFile {
    public enum Source: Equatable, Sendable { case text(String), file(String) }

    public struct Problem: LocalizedError, Equatable, Sendable {
        public let words: String
        public var errorDescription: String? { words }
    }

    static let largest = 100 << 20

    /// Returns the name it got: one that's taken gets a number, so nothing is written over.
    /// - Parameter places: a file is only copied from in here. Lanes may read more of the Mac than the agent
    ///   may, and mustn't fetch it for it.
    public static func add(_ source: Source, named wanted: String?, to folder: URL, from places: [String]) throws -> String {
        var name = plain(wanted ?? ""), from: Int32 = -1
        defer { if from >= 0 { close(from) } }
        if case .file(let path) = source {
            let (file, real) = try find(path, in: places)
            from = file
            if name.isEmpty { name = plain((real as NSString).lastPathComponent) }
        }
        guard !name.isEmpty else { throw Problem(words: "It needs a name, like “Launch plan.md”.") }
        try AppPaths.ensurePrivateDirectory(folder)
        let (free, to) = try make(name, in: folder)
        defer { close(to) }
        do {
            if case .text(let text) = source { try FileHandle(fileDescriptor: to).write(contentsOf: Data(text.utf8)) } else { try Disk.check(fcopyfile(from, to, nil, copyfile_flags_t(COPYFILE_DATA))) }
        } catch {
            unlink(folder.appendingPathComponent(free).path)
            throw error
        }
        return free
    }

    /// Opens a file, and only then looks where it really is: what's put on the way to it in between, a link say, leads nowhere else.
    private static func find(_ path: String, in places: [String]) throws -> (file: Int32, path: String) {
        guard path.hasPrefix("/") else { throw Problem(words: "“path” has to be a whole path, from the first /.") }
        let missing = Problem(words: "There's no file at \(path)."), outside = Problem(words: "Only files in the project's folders can be added this way, and none that are hidden.")
        let file = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        // Whether there's something outside isn't said either.
        guard file >= 0 else { throw isNear(ProjectKey.realPath(URL(fileURLWithPath: path)).path, places) ? missing : outside }
        var name = [CChar](repeating: 0, count: Int(MAXPATHLEN)), about = stat(), problem: Problem?
        if fcntl(file, F_GETPATH, &name) != 0 || !isNear(String(cString: name), places) { problem = outside }
        else if fstat(file, &about) != 0 || about.st_mode & S_IFMT != S_IFREG { problem = missing }
        else if about.st_size > largest { problem = Problem(words: "That file is too big: 100 MB is the most.") }
        if let problem { close(file); throw problem }
        return (file, String(cString: name))
    }

    /// In one of the project's folders, and not among what's hidden there, like .env or a home folder's Library.
    private static func isNear(_ real: String, _ places: [String]) -> Bool {
        places.contains { place in
            let root = ProjectKey.realPath(URL(fileURLWithPath: place)).path
            guard real.hasPrefix(root + "/") else { return false }
            // A chat's own copy of the project sits in a hidden folder of it.
            let rest = real.dropFirst(root.count + 1).replacingOccurrences(of: #"^\.claude/worktrees/[^/]+/"#, with: "", options: .regularExpression)
            var at = String(real.dropLast(rest.count + 1))
            return rest.split(separator: "/").allSatisfy { part in
                at += "/" + part
                var about = stat()
                return !part.hasPrefix(".") && (lstat(at, &about) != 0 || about.st_flags & UInt32(UF_HIDDEN) == 0)
            }
        }
    }

    /// A file's name and nothing else: no folders, nothing hidden.
    static func plain(_ name: String) -> String {
        let last = PromptText.typed(name).split(whereSeparator: { $0 == "/" || $0 == ":" || $0.isNewline }).last.map(String.init) ?? ""
        return String(last.trimmingCharacters(in: .whitespaces).drop { $0 == "." }.prefix(120))
    }

    /// A new file, with a number when the name is taken.
    private static func make(_ name: String, in folder: URL) throws -> (name: String, file: Int32) {
        let stem = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
        var free = name, number = 2
        while true {
            let file = open(folder.appendingPathComponent(free).path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            if file >= 0 { return (free, file) }
            guard errno == EEXIST else { throw Disk.error() }
            free = "\(stem) \(number)" + (ending.isEmpty ? "" : ".\(ending)")
            number += 1
        }
    }
}
