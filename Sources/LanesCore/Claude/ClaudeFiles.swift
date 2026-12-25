import Foundation

/// The lines between the two `---` at the top of a Markdown file: "name: …", "description: …".
enum Frontmatter {
    static func read(_ text: String) -> [String: String] {
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first == "---" else { return [:] }
        var out: [String: String] = [:]
        for (index, line) in lines.enumerated().dropFirst() {
            if line == "---" { break }
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix("#") else { continue }
            let key = String(line[..<colon])
            guard key.range(of: #"^[A-Za-z][\w-]*$"#, options: .regularExpression) != nil else { continue }
            var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            // Written over the lines below it.
            if [">", "|", ">-", "|-"].contains(value), lines.indices.contains(index + 1) { value = lines[index + 1] }
            out[key] = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        return out
    }

    /// What follows it: the file's own words.
    static func body(_ text: String) -> String {
        guard text.hasPrefix("---\n"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) else { return text }
        return String(text[end.upperBound...].drop { $0 != "\n" }).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Something the person wrote for Claude, as a file in an account's folder or a project's `.claude`:
/// a skill, a command, a helper, a way of answering.
public struct ClaudeFile: Equatable, Identifiable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case skill, command, agent, style }

    public let kind: Kind
    /// How Claude Code calls it: the folder's or file's name, unless a helper or a style says its own.
    public let name: String
    public let what: String
    public let file: URL
    /// Only Claude uses it; it isn't in the "/" menu.
    public var hidden = false
    /// A link Lanes or the person made to another folder's.
    public let linked: Bool
    public var id: String { file.path }

    /// Those of one kind in a Claude folder, by name. Reads the first lines of each, never more.
    public static func list(_ kind: Kind, in folder: URL) -> [ClaudeFile] {
        let place = folder.appendingPathComponent(kind == .style ? "output-styles" : "\(kind.rawValue)s", isDirectory: true)
        let found = ((try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? []).filter { !$0.hasPrefix(".") }.prefix(500)
        return found.compactMap { entry -> ClaudeFile? in
            let item = place.appendingPathComponent(entry)
            let file = kind == .skill ? item.appendingPathComponent("SKILL.md") : item
            guard kind == .skill || entry.hasSuffix(".md"), let head = head(file) else { return nil }
            let said = Frontmatter.read(head)
            let own = kind == .skill ? entry : String(entry.dropLast(3))
            let what = said["description"] ?? Frontmatter.body(head).components(separatedBy: "\n").first { !$0.isEmpty }?.trimmingCharacters(in: CharacterSet(charactersIn: "# ")) ?? ""
            return ClaudeFile(kind: kind, name: [.agent, .style].contains(kind) ? said["name"]?.nonEmpty ?? own : own, what: String(what.prefix(240)), file: file,
                              hidden: said["user-invocable"] == "false", linked: EntryLinker.linkDestination(item) != nil)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func head(_ file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4096)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// Words Claude reads before it starts: instructions the person wrote, and notes it keeps itself.
public struct ClaudeNote: Equatable, Identifiable, Sendable {
    public let title: String
    /// What it's about, when the file says.
    public let what: String
    public let file: URL
    public var id: String { file.path }

    /// The account's own `CLAUDE.md` and rules, for every project.
    public static func instructions(accountFolder: URL) -> [ClaudeNote] {
        notes(["CLAUDE.md"], in: accountFolder) + rules(in: accountFolder)
    }

    /// A project's, as Claude Code picks them up from its folder. `AGENTS.md` counts only without the others.
    public static func instructions(project: URL) -> [ClaudeNote] {
        let own = notes(["CLAUDE.md", ".claude/CLAUDE.md", "CLAUDE.local.md"], in: project)
        return (own.isEmpty ? notes(["AGENTS.md", ".claude/AGENTS.md"], in: project) : own) + rules(in: project.appendingPathComponent(".claude"))
    }

    private static func notes(_ names: [String], in folder: URL) -> [ClaudeNote] {
        names.map { ($0, folder.appendingPathComponent($0)) }.filter { FileManager.default.fileExists(atPath: $0.1.path) }
            .map { name, file in
                let brings = ClaudeFile.head(file).map(ClaudeMdImport.contains) == true
                return ClaudeNote(title: name, what: brings ? "Has Claude read the main folder's too" : name.hasSuffix("local.md") ? "Only for you, on this Mac" : "", file: file)
            }
    }

    private static func rules(in folder: URL) -> [ClaudeNote] {
        let place = folder.appendingPathComponent("rules", isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? []).filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") }.sorted().prefix(200).map {
            let file = place.appendingPathComponent($0)
            let paths = ClaudeFile.head(file).map(Frontmatter.read)?["paths"]
            return ClaudeNote(title: "rules/\($0)", what: paths == nil ? "" : "For some files only", file: file)
        }
    }

    /// Where Claude keeps its notes about a project: in the main folder when memory is shared, or
    /// where the account's settings say.
    public static func memoryFolder(project: URL, configFolder: URL, setting: String?, home: URL) -> URL? {
        if let setting { return setting.hasPrefix("~/") ? home.appendingPathComponent(String(setting.dropFirst(2))) : URL(fileURLWithPath: setting) }
        let projects = configFolder.appendingPathComponent("projects", isDirectory: true)
        return ProjectKey.folderName(for: ProjectKey.memoryRoot(for: project), existingIn: projects)
            .map { projects.appendingPathComponent($0).appendingPathComponent("memory", isDirectory: true) }
    }

    /// The notes in a memory folder: its list first, then each one.
    public static func memory(in folder: URL) -> [ClaudeNote] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") }.sorted()
        let topics = names.filter { $0 != "MEMORY.md" }.prefix(300).map { name -> ClaudeNote in
            let file = folder.appendingPathComponent(name)
            let said = ClaudeFile.head(file).map(Frontmatter.read) ?? [:]
            let title = (said["name"]?.nonEmpty ?? String(name.dropLast(3))).replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            return ClaudeNote(title: title.prefix(1).uppercased() + title.dropFirst(), what: said["description"] ?? "", file: file)
        }
        return (names.contains("MEMORY.md") ? [ClaudeNote(title: "The list of notes", what: "Claude reads this first", file: folder.appendingPathComponent("MEMORY.md"))] : []) + topics
    }

    /// Its words, without the lines for Claude Code at the top. A very long one is cut, and says so.
    public static func read(_ file: URL, most: Int = 60_000) -> (text: String, cut: Bool)? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: most + 1) else { return ("", false) }
        return (Frontmatter.body(String(decoding: data.prefix(most), as: UTF8.self)), data.count > most)
    }
}
