import Foundation

/// How a project's conversation with Claude Code reaches the project's folders: through the settings Lanes
/// starts it with. (`--add-dir` asks whether each folder is trusted, again at every start, and would load
/// skills and the like from them. This gives access to the files, and nothing more.)
public enum ProjectAccess {
    /// - Parameters:
    ///   - before: what the person chose.
    ///   - own: the project's own files and memory, which Lanes keeps: read and written without asking, as Claude Code's own memory is.
    ///   - folders: the person's other folders in the project: the same rules as in the main one.
    public static func permissions(_ before: [String: Any], own: [String], folders: [String]) -> [String: Any] {
        var out = before
        out["additionalDirectories"] = (before["additionalDirectories"] as? [String] ?? []) + own + folders
        // Two slashes: from the disk's root (documented). Both ways of writing the place, since Claude Code uses the real one.
        let places = own.flatMap { path in let real = ProjectKey.realPath(URL(fileURLWithPath: path)).path; return real == path ? [path] : [path, real] }
        out["allow"] = (before["allow"] as? [String] ?? []) + places.flatMap { ["Read(/\($0)/**)", "Edit(/\($0)/**)"] }
        return out
    }
}
