import Foundation

/// A file a project keeps for all its chats.
public struct ProjectFile: Equatable, Identifiable, Sendable {
    public let url: URL
    /// From the project's files folder: "report.md", "pictures/cover.png".
    public let name: String
    public let bytes: Int
    public let modified: Date
    public var id: String { url.path }
    public var link: ArtifactLink { ArtifactLink(title: url.lastPathComponent, path: url.path) }
}

extension ProjectPlace {
    /// Versions of a text that couldn't be joined (`SharedText`).
    public var others: URL { folder.appendingPathComponent("other versions", isDirectory: true) }

    /// Its files, the newest first.
    public func listFiles(most: Int = 500) -> [ProjectFile] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let all = FileManager.default.enumerator(at: files, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let root = files.standardizedFileURL.path + "/"
        var out: [ProjectFile] = []
        for case let url as URL in all where out.count < most {
            guard let about = try? url.resourceValues(forKeys: keys), about.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            out.append(ProjectFile(url: url, name: path.hasPrefix(root) ? String(path.dropFirst(root.count)) : url.lastPathComponent, bytes: about.fileSize ?? 0, modified: about.contentModificationDate ?? .distantPast))
        }
        return out.sorted { ($0.modified, $1.name) > ($1.modified, $0.name) }
    }

    /// Whether adding this would take the place of a file with other content.
    public func hasOther(_ source: URL) -> Bool {
        let there = files.appendingPathComponent(source.lastPathComponent)
        return FileManager.default.fileExists(atPath: there.path) && !FileManager.default.contentsEqual(atPath: source.path, andPath: there.path)
    }

    /// Copies a file into the project: the original stays where it is, as it is. Without `replacing`, one
    /// of the same name stays too, and the new one gets a number.
    @discardableResult
    public func add(_ source: URL, replacing: Bool = false) throws -> URL {
        try AppPaths.ensurePrivateDirectory(files)
        let fm = FileManager.default, name = source.lastPathComponent
        var place = files.appendingPathComponent(name)
        // The very same file again, or one that's in the project already.
        if fm.fileExists(atPath: place.path), place.standardizedFileURL == source.standardizedFileURL || fm.contentsEqual(atPath: source.path, andPath: place.path) { return place }
        if fm.fileExists(atPath: place.path), !replacing {
            let base = (name as NSString).deletingPathExtension, kind = (name as NSString).pathExtension
            var number = 2
            repeat {
                place = files.appendingPathComponent("\(base) \(number)" + (kind.isEmpty ? "" : "." + kind))
                number += 1
            } while fm.fileExists(atPath: place.path)
        }
        // Beside it first, so a copy that stops half-way leaves what was there.
        let half = files.appendingPathComponent(".adding-" + UUID().uuidString)
        do {
            try fm.copyItem(at: source, to: half)
            if fm.fileExists(atPath: place.path) { _ = try fm.replaceItemAt(place, withItemAt: half) } else { try fm.moveItem(at: half, to: place) }
        } catch {
            try? fm.removeItem(at: half)
            throw error
        }
        return place
    }

    /// What its agents keep in mind, one file each, without the list of them.
    public func notes() -> [ClaudeNote] {
        ClaudeNote.memory(in: memory).filter { $0.file.lastPathComponent != index.lastPathComponent }.map { note in
            // By its own heading, and what it says first.
            let lines = (ClaudeFile.head(note.file).map(Frontmatter.body) ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let heading = lines.first.flatMap { $0.hasPrefix("# ") ? String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces).nonEmpty : nil }
            let what = note.what.nonEmpty ?? lines.dropFirst(heading == nil ? 0 : 1).first.flatMap(ChatGlance.line) ?? ""
            return ClaudeNote(title: heading ?? note.title, what: what, file: note.file)
        }
    }

    /// A file for a new note, and its line in the list.
    public func addNote(_ title: String) throws -> URL {
        try AppPaths.ensurePrivateDirectory(memory)
        let slug = Account.folderSlug(for: title), base = slug.isEmpty || slug == "account" ? "note" : slug
        var file = memory.appendingPathComponent(base + ".md"), number = 2
        while FileManager.default.fileExists(atPath: file.path) { file = memory.appendingPathComponent("\(base)-\(number).md"); number += 1 }
        try PrivateFile.write(Data("# \(title)\n\n".utf8), to: file)
        let list = SharedText.read(index)
        try PrivateFile.write(Data((list.isEmpty || list.hasSuffix("\n") ? list : list + "\n").appending("- [\(title)](\(file.lastPathComponent))\n").utf8), to: index)
        return file
    }

    /// Takes a note's line out of the list. The note itself is the caller's to put in the Trash.
    public func unlist(_ note: URL) throws {
        let list = SharedText.read(index), kept = list.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.contains("(\(note.lastPathComponent))") }
        if kept.count != list.split(separator: "\n", omittingEmptySubsequences: false).count { try PrivateFile.write(Data(kept.joined(separator: "\n").utf8), to: index) }
    }

    /// What goes to the Trash with the project.
    public struct Contents: Equatable, Sendable {
        public var instructions = false
        public var notes = 0
        public var files = 0
        /// Files in the folder where a project without one of the person's own works.
        public var work = 0
    }

    public func contents() -> Contents {
        var out = Contents()
        out.instructions = !SharedText.read(instructions).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        out.notes = notes().count
        out.files = listFiles().count
        out.work = FileManager.default.enumerator(at: work, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])?
            .lazy.compactMap { $0 as? URL }.prefix(2_000).filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }.count ?? 0
        return out
    }
}

/// A project's icon: a few that suit work of all kinds, and one that suits its name.
public enum ProjectSymbol {
    public static let all = [
        "folder", "cart", "creditcard", "bag", "shippingbox", "hammer", "wrench.and.screwdriver", "gearshape.2",
        "chevron.left.forwardslash.chevron.right", "server.rack", "externaldrive", "globe", "iphone", "desktopcomputer", "bolt", "lock.shield",
        "paintbrush", "paintpalette", "photo", "camera", "film", "music.note", "gamecontroller", "sparkles",
        "book", "books.vertical", "doc.text", "newspaper", "pencil.and.outline", "graduationcap", "magnifyingglass", "lightbulb",
        "chart.bar", "chart.line.uptrend.xyaxis", "briefcase", "person.2", "megaphone", "envelope", "bubble.left.and.bubble.right", "calendar",
        "house", "leaf", "fork.knife", "cup.and.saucer", "airplane", "map", "heart", "flag",
    ]

    private static let words: [(symbol: String, words: [String])] = [
        ("cart", ["checkout", "cart", "shop", "store", "orders", "ecommerce", "متجر", "سلة"]),
        ("creditcard", ["payment", "payments", "billing", "invoice", "invoices", "subscription", "pricing", "دفع", "فواتير"]),
        ("fork.knife", ["recipe", "recipes", "cookbook", "food", "restaurant", "menu", "وصفات", "مطعم"]),
        ("airplane", ["trip", "travel", "holiday", "flight", "سفر", "رحلة"]),
        ("house", ["home", "house", "apartment", "بيت", "منزل"]),
        ("leaf", ["garden", "gardening", "plants", "farm", "حديقة", "زراعة"]),
        ("iphone", ["ios", "iphone", "android", "mobile", "app", "تطبيق"]),
        ("globe", ["website", "site", "web", "landing", "blog", "seo", "موقع"]),
        ("server.rack", ["api", "backend", "server", "infra", "infrastructure", "latency", "database", "migration"]),
        ("lock.shield", ["security", "auth", "login", "privacy", "أمان"]),
        ("book", ["book", "novel", "chapter", "chapters", "guide", "handbook", "docs", "documentation", "كتاب", "دليل"]),
        ("graduationcap", ["course", "lesson", "thesis", "exam", "study", "school", "دورة", "دراسة"]),
        ("chart.bar", ["analytics", "report", "reports", "metrics", "dashboard", "data", "تقرير", "بيانات"]),
        ("megaphone", ["launch", "marketing", "campaign", "ads", "social", "تسويق", "إطلاق"]),
        ("magnifyingglass", ["research", "interviews", "survey", "بحث"]),
        ("paintpalette", ["design", "brand", "logo", "تصميم", "شعار"]),
        ("film", ["video", "film", "youtube", "فيديو"]),
        ("gamecontroller", ["game", "games", "لعبة"]),
        ("ladybug", ["bugs", "bug"]),
        ("calendar", ["event", "wedding", "conference", "schedule", "حفل"]),
    ]

    /// By the first of its words that says what it's about; "folder" when none does.
    public static func suited(to name: String, goal: String = "") -> String {
        for text in [name, goal] {
            let said = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            for word in said { if let found = words.first(where: { $0.words.contains(word) }) { return found.symbol } }
        }
        return "folder"
    }
}
