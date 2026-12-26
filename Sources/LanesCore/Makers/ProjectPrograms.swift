import CryptoKit
import Foundation

/// What a project sets up to start by itself for whoever works in it with Google's Antigravity: hooks, connections,
/// plugins. Claude Code and Grok ask first whether a folder is trusted, and Codex leaves such things out until it is.
/// Antigravity's interface for apps starts them with the first message and says nothing, also for an agent that may only
/// look (tried with 1.6.4). So there Lanes asks, once for each project and what it sets up.
struct ProjectPrograms: Equatable, Sendable {
    /// Names the project and these very files: when one of them changes, it's another.
    let mark: String
    /// Each file, and what it starts.
    let words: String

    /// One for each of the folders that has any.
    static func look(in folders: [String]) -> [ProjectPrograms] {
        folders.reduce(into: []) { found, folder in
            if let one = look(in: folder), !found.contains(where: { $0.mark == one.mark }) { found.append(one) }
        }
    }

    /// Where Antigravity looks: the folder and those around it, up to the top of its repository; without one, only the
    /// folder (antigravity.google/docs/customization-discovery).
    private static func look(in folder: String) -> ProjectPrograms? {
        let start = GitPlace.real(folder)
        var levels = [start]
        while !isTop(levels.last!), levels.last! != "/" { levels.append((levels.last! as NSString).deletingLastPathComponent) }
        let isProject = isTop(levels.last!)
        if !isProject { levels = [start] }
        let top = levels.last!, files = levels.reversed().flatMap(files)
        guard !files.isEmpty else { return nil }
        // A copy of the project has the same ones, and is the same project.
        var mark = SHA256()
        mark.update(data: Data((isProject ? ProjectKey.memoryRoot(for: URL(fileURLWithPath: start)).path : top).utf8))
        var words: [String] = []
        for file in files {
            let name = file.isInside(top) ? file.without(first: top.utf8.count + (top == "/" ? 0 : 1)) : file, real = GitPlace.real(file)
            mark.update(data: Data("\0\(name)\0".utf8))
            guard case .file(let print) = Disk.look(real), let digest = try? Disk.digest(real, isLink: false) else {
                mark.update(data: Data("?".utf8))
                words.append(name + "\n  (Lanes can't read this one)")
                continue
            }
            mark.update(data: Data(digest.utf8))
            let data = print.size < 4 << 20 ? FileManager.default.contents(atPath: real) : nil
            let starts = data.map { (try? JSONSerialization.jsonObject(with: $0)).map(Self.starts) ?? [] } ?? ["(too long to show here)"]
            words.append(([name] + starts.map { "  " + $0.replacingOccurrences(of: "\n", with: "\n  ") }).joined(separator: "\n"))
        }
        return ProjectPrograms(mark: mark.finalize().map { String(format: "%02x", $0) }.joined(), words: words.joined(separator: "\n"))
    }

    private static func isTop(_ folder: String) -> Bool { [".git", ".jj"].contains { Disk.look(folder + "/" + $0) != .nothing } }

    /// Everything in its folders there but what's only read: instructions, skills, and agents to choose from.
    private static func files(in level: String) -> [String] {
        let known = level + "/.gemini/config.json"
        return [".agents", ".agent", "_agents", "_agent"].flatMap { files(under: level + "/" + $0, depth: 5) } + (Disk.look(known) == .nothing ? [] : [known])
    }

    private static let onlyRead: Set = ["skills", "rules", "agents"], lists: Set = ["skills.json", "rules.json", "agents.json"]

    private static func files(under folder: String, depth: Int) -> [String] {
        guard depth > 0 else { return [] }
        return Disk.contents(folder).sorted().flatMap { name -> [String] in
            let path = folder + "/" + name
            guard case .folder = Disk.look(GitPlace.real(path)) else {
                return name.hasPrefix(".DS_") || lists.contains(name) || ["md", "markdown"].contains((name as NSString).pathExtension.lowercased()) ? [] : [path]
            }
            return onlyRead.contains(name) ? [] : files(under: path, depth: depth - 1)
        }
    }

    /// The commands and addresses in one of the files, as they're written there.
    private static func starts(_ value: Any) -> [String] {
        if let list = value as? [Any] { return list.flatMap(starts) }
        guard let one = value as? [String: Any] else { return [] }
        var out: [String] = []
        if let command = one["command"] as? String { out.append(([command] + (one["args"] as? [Any] ?? []).map { "\($0)" }).joined(separator: " ")) }
        for key in ["url", "serverUrl", "httpUrl"] { if let address = one[key] as? String { out.append(address) } }
        return out + one.keys.sorted().flatMap { starts(one[$0]!) }
    }

    static let question = "lanes-trust", yes = "trust"

    static func question(_ found: [ProjectPrograms], _ maker: Maker, _ folder: String) -> MakerQuestion {
        MakerQuestion(id: question, kind: .access, title: "Let this project start its own programs?",
                      reason: "It sets these up for whoever works in it, and \(maker.name) starts them with your first message. Allow it only in a project you trust. Lanes asks again when they change.",
                      detail: ToolWords.cut(found.map(\.words).joined(separator: "\n"), 20_000), folder: folder,
                      options: [.init(id: yes, name: "Trust this project", kind: .allowAlways), .init(id: "no", name: "Not now", kind: .rejectOnce)])
    }
}

/// The projects whose own programs the person lets start, by their marks.
public struct ProjectTrust: Equatable, Sendable {
    public let file: URL
    private static let lock = NSLock()

    public init(file: URL) { self.file = file }

    private func load() -> [String: Date] { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:] }

    func knows(_ mark: String) -> Bool { Self.lock.withLock { load()[mark] != nil } }

    func add(_ marks: [String]) {
        Self.lock.withLock {
            var all = load()
            for mark in marks { all[mark] = Date() }
            if all.count > 500 { all = Dictionary(uniqueKeysWithValues: all.sorted { $0.value > $1.value }.prefix(400).map { ($0.key, $0.value) }) }
            try? AppPaths.ensurePrivateDirectory(file.deletingLastPathComponent())
            if let data = try? JSONEncoder().encode(all) { try? PrivateFile.write(data, to: file) }
        }
    }
}
