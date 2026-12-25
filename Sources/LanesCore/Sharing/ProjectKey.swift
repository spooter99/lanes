import Foundation

/// How Claude Code names a project's folder under `<config>/projects/`
/// (code.claude.com/docs/en/sessions: "working directory path with non-alphanumeric
/// characters replaced by `-`"; names over 200 characters are cut to 200 and get a
/// hash of the full path appended).
///
/// Auto memory uses the git repository's main folder, so worktrees and subfolders
/// of one repository share one memory (code.claude.com/docs/en/memory).
public enum ProjectKey {
    public static let maxLength = 200

    public static func sanitize(_ path: String) -> String {
        String(path.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            let isAlnum = (v >= 48 && v <= 57) || (v >= 65 && v <= 90) || (v >= 97 && v <= 122)
            return isAlnum ? Character(scalar) : "-"
        })
    }

    /// The folder whose memory a session started in `folder` uses: the main folder
    /// of its git repository (worktrees included), or `folder` itself outside git.
    /// Reads `.git` directly, so it never runs `git` (which can pop up an
    /// install dialog on a Mac without developer tools).
    public static func memoryRoot(for folder: URL) -> URL {
        let start = realPath(folder)
        let fm = FileManager.default
        var dirPath = start.path
        while !dirPath.isEmpty {
            let dir = URL(fileURLWithPath: dirPath, isDirectory: true)
            let dotGit = dir.appendingPathComponent(".git")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dotGit.path, isDirectory: &isDir) {
                if isDir.boolValue { return dir }
                // A `.git` file: a worktree or a submodule.
                if let main = mainFolder(fromGitFile: dotGit, in: dir) { return main }
                return dir
            }
            // String paths: URL's deletingLastPathComponent turns "/" into "/..".
            let parent = (dirPath as NSString).deletingLastPathComponent
            if parent == dirPath { break }
            dirPath = parent
        }
        return start
    }

    /// The real path, as Claude Code (Node's realpath) sees it. Foundation's
    /// `resolvingSymlinksInPath` drops a leading `/private` (so `/private/tmp/x` becomes
    /// `/tmp/x`), which would name a different folder than Claude Code does.
    public static func realPath(_ url: URL) -> URL {
        let path = url.standardizedFileURL.path
        guard let resolved = realpath(path, nil) else { return url.standardizedFileURL }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    /// For a worktree's `.git` file ("gitdir: …/.git/worktrees/x"), the repository's main folder.
    static func mainFolder(fromGitFile file: URL, in dir: URL) -> URL? {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) else { return nil }
        let raw = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        let gitDir = raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : dir.appendingPathComponent(raw)
        let commondirFile = gitDir.appendingPathComponent("commondir")
        guard let common = try? String(contentsOf: commondirFile, encoding: .utf8) else {
            return nil // A submodule: its own folder is the project.
        }
        let commonPath = common.trimmingCharacters(in: .whitespacesAndNewlines)
        let commonDir = realPath(commonPath.hasPrefix("/") ? URL(fileURLWithPath: commonPath)
                                 : gitDir.appendingPathComponent(commonPath))
        // The common dir is the main repository's `.git`; the project is its parent.
        return commonDir.lastPathComponent == ".git" ? commonDir.deletingLastPathComponent() : nil
    }

    /// The folder name under `projectsDir` for `root`. For names over 200 characters the
    /// hash isn't documented, so the name is looked up among existing folders; nil when
    /// that isn't certain (the caller then leaves memory unshared for this folder).
    public static func folderName(for root: URL, existingIn projectsDir: URL) -> String? {
        let name = sanitize(root.path)
        if name.count <= maxLength { return name }
        let prefix = String(name.prefix(maxLength))
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: projectsDir.path)) ?? []
        let matches = entries.filter { $0.hasPrefix(prefix) && $0 != prefix }
        return matches.count == 1 ? matches[0] : nil
    }
}
