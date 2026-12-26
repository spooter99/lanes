import Foundation

/// The person's own git, asked quietly: it never waits for typing, runs none of the project's hooks and takes
/// no lock it can do without. Only git's own commands are used, so the person's aliases don't come into it.
struct ProjectGit: Sendable {
    let program: String
    private(set) var folder: String
    var environment: [String: String]
    /// Settings for these commands only, over the ones in the git config.
    var settings: [(String, String)] = [
        ("core.hooksPath", "/dev/null"), ("core.fsmonitor", "false"), ("core.quotePath", "false"), ("core.ignoreStat", "false"),
        ("core.checkStat", "default"), ("core.trustctime", "true"), ("core.safecrlf", "false"), ("diff.suppressBlankEmpty", "false"),
        ("status.showUntrackedFiles", "all"), ("submodule.recurse", "false"), ("protocol.ext.allow", "never"), ("checkout.workers", "4"),
        ("gc.auto", "0"), ("maintenance.auto", "false"), ("color.ui", "false"), ("log.showSignature", "false"), ("core.alternateRefsCommand", "true"),
    ]

    /// Git doesn't go online: not until the project's own config was looked at (`quiet`), and not after it either when that
    /// names a program or a way to go online with (a key's ssh command, a sign-in helper, a proxy). Anything that can write in
    /// the project could have put it there.
    private(set) var staysHere = false
    /// What the person has for these themselves.
    private var before: [String: String] = [:]

    init(program: String, folder: String, environment: [String: String]) { (self.program, self.folder, self.environment) = (program, folder, environment) }

    mutating func stayHere(_ stays: Bool) {
        guard stays != staysHere else { return }
        staysHere = stays
        let ways = ["GIT_ALLOW_PROTOCOL": "none", "GIT_NO_LAZY_FETCH": "1", "GIT_LFS_SKIP_SMUDGE": "1"]
        if stays { before = environment.filter { ways[$0.key] != nil } }
        for (name, value) in ways { environment[name] = stays ? value : before[name] }
    }

    /// Files these commands need, kept for as long as they may be run.
    var scratch: Scratch?

    struct Answer { let out: Data, code: Int32, said: String }

    /// - Parameter environment: the person's shell environment. An app opened from the Dock has a short PATH,
    ///   and git may need programs of theirs (Git LFS).
    static func find(_ environment: [String: String], in folder: String) async throws -> ProjectGit {
        var clean = environment.filter { name, _ in
            !name.hasPrefix("GIT_") || name.hasPrefix("GIT_LFS_") || ["GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM", "GIT_CONFIG_NOSYSTEM", "GIT_SSH", "GIT_SSH_COMMAND"].contains(name)
        }
        clean.merge(["GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0", "GIT_ASKPASS": "/usr/bin/false", "SSH_ASKPASS": "/usr/bin/false",
                     "SSH_ASKPASS_REQUIRE": "never", "GCM_INTERACTIVE": "never", "GIT_EDITOR": "/usr/bin/true", "LC_ALL": "en_US.UTF-8", "LANGUAGE": "en"]) { $1 }
        let folders = (environment["PATH"] ?? "").split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        for path in folders.filter({ $0.hasPrefix("/") }).map({ $0 + "/git" }) where FileManager.default.isExecutableFile(atPath: path) {
            // Without Apple's developer tools, the Mac's own `git` only opens a window that offers to install them.
            if path == "/usr/bin/git" {
                guard case .success(let tools) = await ProcessRunner.run("/usr/bin/xcode-select", ["-p"], environment: clean), tools.exitCode == 0 else { continue }
            }
            var git = ProjectGit(program: path, folder: folder, environment: clean)
            git.stayHere(true)
            return git
        }
        throw ProjectCopy.Problem.cannot("Git isn't installed on this Mac. It comes with Apple's command line tools: run “xcode-select --install” in Terminal.")
    }

    func at(_ folder: String) -> ProjectGit {
        var git = self
        git.folder = folder
        return git
    }

    /// Runs it, whatever the answer. Again when git tripped over a worktree that someone is making this very moment:
    /// it looks at all of them, and gives up on one that's only half there. That's before it does anything itself,
    /// except when it makes one.
    func ask(_ arguments: [String], input: Data? = nil, timeout: TimeInterval = 120, max: Int = 1 << 30) async throws -> Answer {
        for wait in [20, 50, 100, 200, 400] as [UInt64] {
            let answer = try await run(arguments, input: input, timeout: timeout, max: max)
            guard Self.isTooEarly(answer), !arguments.starts(with: ["worktree", "add"]) else { return answer }
            try await Task.sleep(nanoseconds: wait * 1_000_000)
        }
        return try await run(arguments, input: input, timeout: timeout, max: max)
    }

    static func isTooEarly(_ answer: Answer) -> Bool { answer.code != 0 && answer.said.contains("failed to read") && answer.said.contains("/commondir") }

    private func run(_ arguments: [String], input: Data?, timeout: TimeInterval, max: Int) async throws -> Answer {
        var environment = environment
        environment["GIT_CONFIG_COUNT"] = String(settings.count)
        for (n, setting) in settings.enumerated() {
            environment["GIT_CONFIG_KEY_\(n)"] = setting.0
            environment["GIT_CONFIG_VALUE_\(n)"] = setting.1
        }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else {
            throw ProjectCopy.Problem.cannot("The folder “\((folder as NSString).lastPathComponent)” isn't there any more.")
        }
        switch await ProcessRunner.run(program, arguments, environment: environment, currentDirectory: URL(fileURLWithPath: folder, isDirectory: true), timeout: timeout, maxOutput: max, input: input) {
        case .failure(let error): throw ProjectCopy.Problem.cannot("Git didn't start. " + error.localizedDescription)
        case .success(let done) where done.timedOut: throw ProjectCopy.Problem.cannot("Git took too long and was stopped.")
        case .success(let done): return Answer(out: done.stdout, code: done.exitCode, said: done.stderrText)
        }
    }

    /// Runs it, and it has to work.
    @discardableResult
    func tell(_ arguments: [String], input: Data? = nil, timeout: TimeInterval = 120, max: Int = 1 << 30) async throws -> Data {
        let answer = try await ask(arguments, input: input, timeout: timeout, max: max)
        guard answer.code == 0 else { throw problem(answer.said) }
        return answer.out
    }

    func problem(_ said: String) -> ProjectCopy.Problem {
        // git doesn't always say that it was for want of room.
        var disk = statfs()
        let isFull = statfs(folder, &disk) == 0 && UInt64(disk.f_bavail) * UInt64(disk.f_bsize) < 16 << 20
        return .cannot(isFull && said.contains("write") ? Self.full : Self.words(said))
    }

    static let full = "The disk is full."

    func line(_ arguments: [String]) async throws -> String {
        String(decoding: try await tell(arguments), as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    /// nil when it says no.
    func maybe(_ arguments: [String]) async throws -> String? {
        let answer = try await ask(arguments)
        let text = String(decoding: answer.out, as: UTF8.self).trimmingCharacters(in: .newlines)
        return answer.code == 0 && !text.isEmpty ? text : nil
    }

    func commit(_ name: String) async throws -> String? { try await maybe(["rev-parse", "--verify", "--quiet", "--end-of-options", name + "^{commit}"]) }

    /// What git's complaint means for the person.
    static func words(_ said: String) -> String {
        func has(_ parts: String...) -> Bool { parts.contains { said.localizedCaseInsensitiveContains($0) } }
        if has("not a git repository") { return "This folder isn't in a git project, so a copy can't be made of it." }
        if has("must be run in a work tree") { return "This is git's own folder, without the project's files." }
        if has("dubious ownership") { return "This project's folder belongs to another user of this Mac, so git leaves it alone." }
        if has("no space left on device") { return full }
        if has("git-lfs", "smudge filter lfs") { return "This project keeps big files with Git LFS, and that didn't work: " + last(said) }
        if has(".lock': File exists", "Unable to create") && has(".lock") { return "Git is busy in this project. Try again in a moment." }
        if has("permission denied", "operation not permitted") { return "Lanes isn't allowed to use some of the project's files: " + last(said) }
        return "Git says: " + last(said)
    }

    private static func last(_ said: String) -> String {
        let lines = said.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("hint:") }
        guard let line = lines.last(where: { $0.hasPrefix("fatal:") || $0.hasPrefix("error:") }) ?? lines.last else { return "nothing, but it didn't work." }
        return String((line.hasPrefix("fatal: ") || line.hasPrefix("error: ") ? line.dropFirst(7) : line[...]).prefix(300))
    }

    /// Names separated by a zero byte, as git gives them with `-z`.
    static func names(_ data: Data) throws -> [String] {
        try data.split(separator: 0).map {
            guard let name = String(data: $0, encoding: .utf8) else { throw ProjectCopy.Problem.cannot("A file in this project has a name that isn't text, which this Mac can't keep.") }
            return name
        }
    }

    static func list(_ names: some Sequence<String>) -> Data {
        names.reduce(into: Data()) { $0.append(contentsOf: $1.utf8); $0.append(0) }
    }
}

/// One checkout of a git project: the project itself, or a worktree of it.
struct GitPlace: Sendable {
    var git: ProjectGit
    /// The top of its files, by its real path.
    let top: String
    /// Its own git folder, and the one all of the project's checkouts share.
    let own: String, shared: String
    /// Where the folder asked about is under the top: "", "web" or "web/src".
    let prefix: String
    let index: String, objects: String
    /// Filters of the project's own that don't run here, so files that go through them are as git keeps them.
    var unfiltered: [String] = []
    var isLinked: Bool { own != shared }

    static func at(_ folder: String, _ environment: [String: String]) async throws -> GitPlace {
        try await at(folder, git: ProjectGit.find(environment, in: folder))
    }

    static func at(_ folder: String, git: ProjectGit) async throws -> GitPlace {
        let git = git.at(folder)
        let text = String(decoding: try await git.tell(["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-dir", "--git-common-dir", "--git-path", "index", "--git-path", "objects", "--show-prefix"]), as: UTF8.self)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        // The last line can be empty, and there's an end of line after it. A path with an end of line in it makes more of them.
        guard lines.count == 7 else { throw ProjectCopy.Problem.cannot("This project's folder has a name with several lines, which Lanes doesn't take on.") }
        // A project's config can say that its files are in any folder of the Mac, another project's too, and results would be written there.
        guard gitFolder(of: lines[0]) == real(lines[1]) else { throw ProjectCopy.Problem.cannot("This project's git settings say its files are in another folder, so Lanes leaves it alone.") }
        return GitPlace(git: git.at(lines[0]), top: real(lines[0]), own: real(lines[1]), shared: real(lines[2]),
                        prefix: String(lines[5].hasSuffix("/") ? lines[5].dropLast() : lines[5][...]), index: lines[3], objects: lines[4])
    }

    /// The git folder a folder's own `.git` leads to: it is one, or it's a file that says where that is.
    private static func gitFolder(of top: String) -> String? {
        let path = real(top + "/.git")
        guard case .file = Disk.look(path) else { return path }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8), text.hasPrefix("gitdir: ") else { return nil }
        let place = text.dropFirst(8).trimmingCharacters(in: .newlines)
        return real(place.hasPrefix("/") ? place : top + "/" + place)
    }

    static func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    struct Checkout { var path = "", isBare = false }

    /// Every checkout of the project, the main one first.
    func checkouts() async throws -> [Checkout] {
        var all: [Checkout] = []
        for part in String(decoding: try await git.tell(["worktree", "list", "--porcelain", "-z"]), as: UTF8.self).split(separator: "\0") {
            if part.hasPrefix("worktree ") { all.append(Checkout(path: Self.real(String(part.dropFirst(9))))) } else if part == "bare", !all.isEmpty { all[all.count - 1].isBare = true }
        }
        return all
    }

    /// The project's main checkout: where copies go, so that one is never inside another. This one, when the main one has no files.
    func main() async throws -> GitPlace {
        guard isLinked, let first = try await checkouts().first, !first.isBare, let place = try? await GitPlace.at(first.path, git: git), place.shared == shared, !place.isLinked, place.top == first.path else { return self }
        return place
    }

    /// Something git is in the middle of here: "A rebase".
    var underWay: String? {
        [("rebase-merge", "A rebase"), ("rebase-apply", "A rebase"), ("MERGE_HEAD", "A merge"), ("CHERRY_PICK_HEAD", "A cherry-pick"), ("REVERT_HEAD", "A revert")]
            .first { FileManager.default.fileExists(atPath: own + "/" + $0.0) }?.1
    }

    /// The settings that name a program git runs here, or a way to go online that could read along.
    private static let programs = #"^((filter|hook)\..*\.[a-z]+|lfs\.(customtransfer|extension)\..*|remote\..*\.(uploadpack|proxy)|credential\.(.*\.)?helper|core\.(sshcommand|gitproxy)|http\.(.*\.)?(proxy|sslverify|sslcainfo|sslcapath))$"#

    /// Without hooks, also the ones newer gits take from the config. In a copy also without the filters the
    /// project's own config sets: they're programs, and anything that can write in the project could have put
    /// one there. Claude Code makes its copies the same way. The person's own still run; Git LFS only while the
    /// project's config doesn't name programs for it.
    func quiet(filters: Bool) async throws -> GitPlace {
        let answer = try await git.ask(["config", "--show-scope", "-z", "--get-regexp", Self.programs])
        var place = self
        // 1: it has none of these.
        guard answer.code < 2 else { throw git.problem(answer.said) }
        place.git.stayHere(false)
        let parts = String(decoding: answer.out, as: UTF8.self).split(separator: "\0", omittingEmptySubsequences: false)
        var theirs: [String: String] = [:], own: [String] = [], hooks: [String] = [], lfs = false
        for (scope, entry) in stride(from: 0, to: parts.count - 1, by: 2).map({ (parts[$0], parts[$0 + 1]) }) {
            let key = String(entry.prefix { $0 != "\n" }), value = String(entry.dropFirst(key.count + 1))
            if key.hasPrefix("lfs.") {
                if ["local", "worktree"].contains(scope), !own.contains("lfs") { own.append("lfs"); lfs = true }
                continue
            }
            if !key.hasPrefix("filter."), !key.hasPrefix("hook.") {
                if ["local", "worktree"].contains(scope) { place.git.stayHere(true) }
                continue
            }
            guard let start = key.firstIndex(of: "."), let end = key.lastIndex(of: "."), start < end else { continue }
            let name = String(key[key.index(after: start)..<end])
            if key.hasPrefix("hook.") { if !hooks.contains(name) { hooks.append(name) } }
            else if scope == "global" || scope == "system" { theirs[key] = value }
            else if scope != "command", !own.contains(name) { own.append(name) }
        }
        if filters { own = [] }
        if lfs { theirs = theirs.filter { !$0.key.hasPrefix("filter.lfs.") } }
        for name in own {
            for (part, none) in [("clean", ""), ("smudge", ""), ("process", ""), ("required", "false")] { place.git.settings.append(("filter.\(name).\(part)", theirs["filter.\(name).\(part)"] ?? none)) }
        }
        for name in hooks { place.git.settings.append(("hook.\(name).enabled", "false")) }
        place.unfiltered = own.filter { theirs["filter.\($0).clean"] == nil && theirs["filter.\($0).process"] == nil }
        return place
    }
}

/// A folder for one piece of work, gone when it's done.
final class Scratch: Sendable {
    let path: String

    init() throws {
        path = GitPlace.real(NSTemporaryDirectory()) + "/lanes-copy-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    deinit { try? FileManager.default.removeItem(atPath: path) }
}
