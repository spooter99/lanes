import Foundation
import CryptoKit

/// Shares the main folder's settings with an account by copying them one way,
/// main → account, each time a session starts (PLAN.md §4.6). Not a link:
/// Claude Code won't save settings through a link.
///
/// Rules:
/// - Objects merge key by key. Text, numbers and true/false from the main settings
///   replace the account's.
/// - Lists are combined, the way Claude Code combines them across its own settings
///   files: the main settings' entries are added to the account's list, and the
///   account's own entries (its own deny rules, say) always stay.
/// - The account's own keys, which the main settings don't have, stay.
/// - A value or list entry Lanes copied earlier that the main settings no longer have
///   is removed again, unless the account changed the value since.
/// - Keys that change how an account signs in are never copied.
public enum SettingsSync {
    /// What Lanes copied last time, as hashes by key path. Hashes only, so no setting
    /// values (which can include keys in `env`) are stored by Lanes.
    public struct State: Codable, Equatable, Sendable {
        /// Values Lanes copied, other than lists: the hash of each.
        public var copied: [String: String]
        /// Entries Lanes added to the account's lists: their hashes, by the list's key path.
        public var addedToLists: [String: [String]]

        public init(copied: [String: String] = [:], addedToLists: [String: [String]] = [:]) {
            self.copied = copied
            self.addedToLists = addedToLists
        }

        public var isEmpty: Bool { copied.isEmpty && addedToLists.isEmpty }

        enum CodingKeys: String, CodingKey { case copied, addedToLists }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            copied = try c.decodeIfPresent([String: String].self, forKey: .copied) ?? [:]
            addedToLists = try c.decodeIfPresent([String: [String]].self, forKey: .addedToLists) ?? [:]
        }
    }

    /// The main settings minus what must never be shared.
    public static func shareable(_ source: [String: Any]) -> [String: Any] {
        var out = source
        for key in EnvironmentPolicy.signInSettingsKeys { out.removeValue(forKey: key) }
        if var env = out["env"] as? [String: Any] {
            for name in env.keys where EnvironmentPolicy.isSignInVariable(name) || name == "CLAUDE_CONFIG_DIR" {
                env.removeValue(forKey: name)
            }
            if env.isEmpty { out.removeValue(forKey: "env") } else { out["env"] = env }
        }
        return out
    }

    /// Leaf values by path. Objects are walked into, so an empty object adds nothing
    /// (it must never replace the account's own object); anything else is a leaf.
    static func leaves(_ object: [String: Any], prefix: [String] = []) -> [[String]: Any] {
        var out: [[String]: Any] = [:]
        for (key, value) in object {
            let path = prefix + [key]
            if let child = value as? [String: Any] {
                for (p, v) in leaves(child, prefix: path) { out[p] = v }
            } else {
                out[path] = value
            }
        }
        return out
    }

    static func pathKey(_ path: [String]) -> String {
        // JSON keeps it unambiguous even when keys contain dots.
        (try? String(data: JSONSerialization.data(withJSONObject: path), encoding: .utf8)) ?? path.joined(separator: ".")
    }

    static func hash(_ value: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: ["v": value], options: [.sortedKeys])) ?? Data()
        return SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func value(at path: [String], in object: [String: Any]) -> Any? {
        var current: Any = object
        for key in path {
            guard let dict = current as? [String: Any], let next = dict[key] else { return nil }
            current = next
        }
        return current
    }

    static func setting(_ value: Any?, at path: [String], in object: [String: Any]) -> [String: Any] {
        guard let first = path.first else { return object }
        var copy = object
        if path.count == 1 {
            copy[first] = value
            return copy
        }
        let child = (copy[first] as? [String: Any]) ?? [:]
        let updated = setting(value, at: Array(path.dropFirst()), in: child)
        if updated.isEmpty && value == nil && copy[first] is [String: Any] {
            copy.removeValue(forKey: first)
        } else {
            copy[first] = updated
        }
        return copy
    }

    static func path(fromKey key: String) -> [String]? {
        guard let data = key.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String]
    }

    /// The merged settings and the new state.
    public static func merge(current: [String: Any], source: [String: Any], previous: State) -> ([String: Any], State) {
        let sourceLeaves = leaves(shareable(source))
        let currentLeaves = leaves(current)
        var result = current
        let sourceKeys = Set(sourceLeaves.keys.map(pathKey))

        // Values Lanes copied before, that the main settings dropped,
        // unless the account changed them since.
        for (key, oldHash) in previous.copied where !sourceKeys.contains(key) {
            guard let path = path(fromKey: key), let currentValue = currentLeaves[path],
                  hash(currentValue) == oldHash else { continue }
            result = setting(nil, at: path, in: result)
        }
        // Entries Lanes added to a list that the main settings dropped altogether.
        for (key, added) in previous.addedToLists where !sourceKeys.contains(key) {
            guard let path = path(fromKey: key), let list = currentLeaves[path] as? [Any] else { continue }
            let addedHashes = Set(added)
            let remaining = list.filter { !addedHashes.contains(hash($0)) }
            if remaining.count != list.count {
                result = setting(remaining.isEmpty ? nil : remaining, at: path, in: result)
            }
        }

        var state = State()
        for (path, value) in sourceLeaves {
            let key = pathKey(path)
            let existing = currentLeaves[path]
            if let mainList = value as? [Any], existing == nil || existing is [Any] {
                let (combined, added) = combine(own: existing as? [Any] ?? [], main: mainList,
                                                addedBefore: addedBefore(key, previous: previous, current: existing))
                result = setting(combined, at: path, in: result)
                if !added.isEmpty { state.addedToLists[key] = added }
            } else {
                result = setting(value, at: path, in: result)
                state.copied[key] = hash(value)
            }
        }
        return (result, state)
    }

    /// The account's list with the main list's entries added. Entries Lanes added before
    /// that the main list no longer has are taken out; the account's own entries stay.
    /// Returns the list and the hashes of the entries that are Lanes' additions.
    static func combine(own: [Any], main: [Any], addedBefore: Set<String>) -> ([Any], [String]) {
        let mainHashes = Set(main.map(hash))
        var combined = own.filter { item in
            let h = hash(item)
            return !addedBefore.contains(h) || mainHashes.contains(h)
        }
        var present = Set(combined.map(hash))
        var added = addedBefore.intersection(mainHashes)
        for item in main {
            let h = hash(item)
            guard !present.contains(h) else { continue }
            combined.append(item)
            present.insert(h)
            added.insert(h)
        }
        return (combined, added.sorted())
    }

    /// The entries Lanes added to a list last time. Before lists were combined, Lanes
    /// copied whole lists: if the account's list is still exactly that copy, all of it
    /// was Lanes'.
    static func addedBefore(_ key: String, previous: State, current: Any?) -> Set<String> {
        if let added = previous.addedToLists[key] { return Set(added) }
        if let oldHash = previous.copied[key], let list = current as? [Any], hash(list) == oldHash {
            return Set(list.map(hash))
        }
        return []
    }

    public enum SyncOutcome: Equatable, Sendable {
        case unchanged
        case updated(backup: URL?)
        /// The account's settings.json is a link or unreadable; Lanes leaves it alone.
        case skipped(reason: String)
    }

    /// Copies `<source>/settings.json` into `<target>/settings.json` under the rules above.
    /// Before the first change, the account's file is backed up in `<target>/.lanes-backup/`.
    public static func sync(sourceFolder: URL, targetFolder: URL, previous: State) throws -> (SyncOutcome, State) {
        let fm = FileManager.default
        let sourceFile = sourceFolder.appendingPathComponent("settings.json")
        let targetFile = targetFolder.appendingPathComponent("settings.json")

        if EntryLinker.linkDestination(targetFile) != nil {
            return (.skipped(reason: "This account's settings.json is a link, so Lanes leaves it alone."), previous)
        }
        var source: [String: Any] = [:]
        if fm.fileExists(atPath: sourceFile.path) {
            // A main settings.json that's mid-save (an editor may empty it first) or broken
            // mustn't strip the copied settings.
            guard let data = try? Data(contentsOf: sourceFile), let parsed = try? parseObject(data, emptyIsValid: false) else {
                return (.skipped(reason: "The main settings.json is empty or isn't valid JSON right now, so nothing was copied."), previous)
            }
            source = parsed
        }
        var current: [String: Any] = [:]
        if fm.fileExists(atPath: targetFile.path) {
            guard let parsed = try? readObject(targetFile) else {
                return (.skipped(reason: "This account's settings.json isn't valid JSON, so Lanes leaves it alone."), previous)
            }
            current = parsed
        }
        let (merged, state) = merge(current: current, source: source, previous: previous)
        if NSDictionary(dictionary: merged).isEqual(to: current) { return (.unchanged, state) }

        var backup: URL?
        if fm.fileExists(atPath: targetFile.path) {
            backup = try Backup.saveOnce(targetFile, in: targetFolder, label: "settings.json")
        }
        try writeObject(merged, to: targetFile)
        return (.updated(backup: backup), state)
    }

    /// Reads a settings file; an empty one counts as no settings.
    static func readObject(_ url: URL) throws -> [String: Any] {
        try parseObject(try Data(contentsOf: url), emptyIsValid: true)
    }

    static func parseObject(_ data: Data, emptyIsValid: Bool) throws -> [String: Any] {
        if String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if emptyIsValid { return [:] }
            throw CocoaError(.fileReadCorruptFile)
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }

    static func writeObject(_ object: [String: Any], to url: URL) throws {
        var data = try JSONSerialization.data(withJSONObject: object,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try data.write(to: url, options: .atomic)
    }
}

/// Copies of account files Lanes is about to change, kept in `<account>/.lanes-backup/`.
public enum Backup {
    /// Saves one copy per file name (the first one Lanes saw), and returns where.
    public static func saveOnce(_ file: URL, in folder: URL, label: String) throws -> URL {
        let fm = FileManager.default
        let dir = folder.appendingPathComponent(".lanes-backup", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let existing = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix(label + ".") }
        if let first = existing.sorted().first { return dir.appendingPathComponent(first) }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let destination = dir.appendingPathComponent("\(label).\(stamp)")
        try fm.copyItem(at: file, to: destination)
        return destination
    }
}
