import Foundation

/// Shares skills, agents, commands, output styles and rules by linking each entry
/// of the main folder into the account's folder, one by one.
///
/// - Linked skills are documented (code.claude.com/docs/en/skills); Claude Code
///   reads through the link, and refuses to write through it, pointing Claude at the
///   real file in the main folder instead (code.claude.com/docs/en/errors).
/// - `skills/synced` belongs to each account (claude.ai syncs it), so it's never linked.
/// - An entry the account already has stays; it's reported as a conflict.
/// - Lanes only ever removes links it made itself (`managed`), and only while they
///   still point into the main folder. Links the person made by hand are left alone.
/// - If the account's `<kind>` folder is itself a link, Lanes leaves it alone: writing
///   into it would write wherever it points.
public enum EntryLinker {
    public enum Kind: String, CaseIterable, Sendable {
        case skills, agents, commands
        case outputStyles = "output-styles"
        case rules
    }

    public static let reserved: [Kind: Set<String>] = [.skills: ["synced"]]

    public struct Result: Equatable, Sendable {
        public var linked: [String] = []
        public var alreadyLinked: [String] = []
        /// Entries the account has itself; kept.
        public var conflicts: [String] = []
        /// Links to entries that no longer exist in the main folder; removed.
        public var removedStale: [String] = []
        /// True when the account's folder for this kind is a link, so nothing was done.
        public var skippedLinkedFolder = false
        /// The links Lanes now manages here (entry names).
        public var managed: Set<String> = []
    }

    /// Makes `target/<kind>` mirror `source/<kind>` with links, keeping the account's own entries.
    /// `managed` names the links Lanes made before.
    @discardableResult
    public static func sync(kind: Kind, sourceFolder: URL, targetFolder: URL, managed: Set<String> = []) throws -> Result {
        let fm = FileManager.default
        let sourceDir = sourceFolder.appendingPathComponent(kind.rawValue, isDirectory: true)
        let targetDir = targetFolder.appendingPathComponent(kind.rawValue, isDirectory: true)
        var result = Result()
        if linkDestination(targetDir) != nil {
            result.skippedLinkedFolder = true
            result.managed = managed
            return result
        }
        let reservedNames = reserved[kind] ?? []

        let sourceEntries = ((try? fm.contentsOfDirectory(atPath: sourceDir.path)) ?? [])
            .filter { !$0.hasPrefix(".") && !reservedNames.contains($0) }
            .sorted()

        if !sourceEntries.isEmpty, !fm.fileExists(atPath: targetDir.path) {
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        }

        var stillManaged = Set<String>()
        for entry in sourceEntries {
            let sourceEntry = sourceDir.appendingPathComponent(entry)
            let targetEntry = targetDir.appendingPathComponent(entry)
            if let destination = linkDestination(targetEntry) {
                if sameFile(destination, sourceEntry) {
                    result.alreadyLinked.append(entry)
                    if managed.contains(entry) { stillManaged.insert(entry) }
                } else {
                    result.conflicts.append(entry)
                }
            } else if exists(targetEntry) {
                result.conflicts.append(entry)
            } else {
                try fm.createSymbolicLink(at: targetEntry, withDestinationURL: sourceEntry)
                result.linked.append(entry)
                stillManaged.insert(entry)
            }
        }

        // Remove Lanes' own links whose entry is gone from the main folder.
        for entry in managed.subtracting(stillManaged).sorted() {
            let targetEntry = targetDir.appendingPathComponent(entry)
            guard let destination = linkDestination(targetEntry), names(destination, inside: sourceDir),
                  !exists(destination) else { continue }
            try fm.removeItem(at: targetEntry)
            result.removedStale.append(entry)
        }
        result.managed = stillManaged
        return result
    }

    /// Removes the links Lanes made (`managed`) that still point into `source/<kind>`. Nothing else.
    @discardableResult
    public static func unlinkAll(kind: Kind, sourceFolder: URL, targetFolder: URL, managed: Set<String>) throws -> [String] {
        let fm = FileManager.default
        let sourceDir = sourceFolder.appendingPathComponent(kind.rawValue, isDirectory: true)
        let targetDir = targetFolder.appendingPathComponent(kind.rawValue, isDirectory: true)
        guard linkDestination(targetDir) == nil else { return [] }
        var removed: [String] = []
        for entry in managed.sorted() {
            let targetEntry = targetDir.appendingPathComponent(entry)
            guard let destination = linkDestination(targetEntry), names(destination, inside: sourceDir) else { continue }
            try fm.removeItem(at: targetEntry)
            removed.append(entry)
        }
        return removed
    }

    // MARK: Helpers

    /// Where a symbolic link points (absolute), or nil if `url` isn't a link.
    static func linkDestination(_ url: URL) -> URL? {
        guard let raw = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) else { return nil }
        return raw.hasPrefix("/") ? URL(fileURLWithPath: raw)
            : url.deletingLastPathComponent().appendingPathComponent(raw)
    }

    /// True if something exists at `url` (a broken link counts).
    static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    static func sameFile(_ a: URL, _ b: URL) -> Bool {
        canonicalPath(a) == canonicalPath(b)
    }

    static func isInside(_ url: URL, _ dir: URL) -> Bool {
        canonicalPath(url).hasPrefix(canonicalPath(dir) + "/")
    }

    /// True if a link's destination names an entry inside `dir`. Unlike `isInside`, the last
    /// part isn't followed: an entry of the main folder can itself be a link to elsewhere
    /// (skills other tools install often are), and Lanes' link to that entry is still its own.
    static func names(_ destination: URL, inside dir: URL) -> Bool {
        let last = destination.lastPathComponent
        guard !last.isEmpty, last != ".", last != ".." else { return isInside(destination, dir) }
        let parent = canonicalPath(destination.deletingLastPathComponent())
        return (parent + "/" + last).hasPrefix(canonicalPath(dir) + "/")
    }

    /// The real path of the deepest part that exists, plus the rest. Works for paths
    /// that no longer exist (a stale link's target), and keeps `/private` the same way
    /// on both sides (Foundation's standardising drops it only for paths that exist).
    public static func canonicalPath(_ url: URL) -> String {
        var existing = url.path
        var rest: [String] = []
        let fm = FileManager.default
        while !existing.isEmpty, existing != "/", !fm.fileExists(atPath: existing) {
            rest.insert((existing as NSString).lastPathComponent, at: 0)
            existing = (existing as NSString).deletingLastPathComponent
        }
        let base = ProjectKey.realPath(URL(fileURLWithPath: existing.isEmpty ? "/" : existing)).path
        return ([base] + rest).joined(separator: "/").replacingOccurrences(of: "//", with: "/")
    }
}
