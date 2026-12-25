import Foundation

/// Commands and skills the person added: Markdown files in `commands/` and folders with a `SKILL.md`
/// in `skills/`, in the account's folder and in the project's `.claude`. Lanes reads their name and
/// description to list them after "/"; Claude Code runs them.
public struct OwnCommand: Equatable, Sendable {
    public let name: String
    public let what: String
    public var isSkill = false

    public static func list(configFolder: URL, project: URL) -> [OwnCommand] {
        var places = [project.appendingPathComponent(".claude")]
        let root = ProjectKey.memoryRoot(for: project).appendingPathComponent(".claude")
        if root.path != places[0].path { places.append(root) }
        places.append(configFolder)
        var seen = Set<String>()
        return places.flatMap(list(in:)).filter { seen.insert($0.name).inserted }.sorted { $0.name < $1.name }
    }

    private static func list(in folder: URL) -> [OwnCommand] {
        let fm = FileManager.default
        var out: [OwnCommand] = []
        let skills = folder.appendingPathComponent("skills")
        for name in ((try? fm.contentsOfDirectory(atPath: skills.path)) ?? []).prefix(300) where !name.hasPrefix(".") {
            if let command = read(skills.appendingPathComponent(name).appendingPathComponent("SKILL.md"), name: name) { out.append(OwnCommand(name: command.name, what: command.what, isSkill: true)) }
        }
        let commands = folder.appendingPathComponent("commands")
        for name in ((try? fm.contentsOfDirectory(atPath: commands.path)) ?? []).prefix(300) where name.hasSuffix(".md") {
            if let command = read(commands.appendingPathComponent(name), name: String(name.dropLast(3))) { out.append(command) }
        }
        return out
    }

    private static func read(_ file: URL, name: String) -> OwnCommand? {
        guard name.range(of: #"^[\p{L}\p{N}][\p{L}\p{N}_:.-]*$"#, options: .regularExpression) != nil,
              let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
        guard let command = parse(head, name: name) else { return nil }
        return command
    }

    /// From the lines between the two `---` at the file's top. nil for one only Claude may use.
    static func parse(_ head: String, name: String) -> OwnCommand? {
        let lines = head.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first == "---" else {
            let first = lines.first { !$0.isEmpty }?.trimmingCharacters(in: CharacterSet(charactersIn: "# ")) ?? ""
            return OwnCommand(name: "/" + name, what: short(first))
        }
        var what = ""
        for (index, line) in lines.enumerated().dropFirst() {
            if line == "---" { break }
            if line.lowercased().replacingOccurrences(of: " ", with: "") == "user-invocable:false" { return nil }
            guard line.hasPrefix("description:") else { continue }
            what = String(line.dropFirst("description:".count)).trimmingCharacters(in: .whitespaces)
            // Written over the lines below it.
            if [">", "|", ">-", "|-", ""].contains(what), lines.indices.contains(index + 1) { what = lines[index + 1] }
        }
        return OwnCommand(name: "/" + name, what: short(what))
    }

    /// Its first sentence, without quotes: these can be a paragraph long.
    private static func short(_ text: String) -> String {
        let plain = String(String.UnicodeScalarView(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        let clean = plain.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        let end = clean.range(of: ". ")?.lowerBound ?? clean.endIndex
        return String(clean[..<end].prefix(160))
    }
}
