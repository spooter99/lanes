import Foundation

/// The saved list of accounts and the app's preferences (`accounts.json`).
/// It never holds secrets: no tokens, no keys.
public struct LanesState: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var version: Int
    public var accounts: [Account]
    public var preferences: Preferences

    public init(accounts: [Account] = [], preferences: Preferences = Preferences()) {
        self.version = LanesState.currentVersion
        self.accounts = accounts
        self.preferences = preferences
    }
}

public enum StoreError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case newerVersion(Int)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let detail): return "Lanes couldn't read its saved accounts: \(detail)"
        case .newerVersion(let v): return "These accounts were saved by a newer version of Lanes (format \(v)). Update Lanes to open them."
        }
    }
}

/// Reads and writes `LanesState`. Writes are atomic and private (0600).
public struct AccountStore: Sendable {
    public let file: URL
    /// Daily copies, to fall back on when the file can't be read.
    public let copies: SafetyCopies?

    public init(file: URL, copies: SafetyCopies? = nil) {
        self.file = file
        self.copies = copies
    }

    public func load() throws -> LanesState { try Self.load(file) }

    private static func load(_ file: URL) throws -> LanesState {
        guard FileManager.default.fileExists(atPath: file.path) else { return LanesState() }
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            throw StoreError.unreadable(error.localizedDescription)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let state = try decoder.decode(LanesState.self, from: data)
            if state.version > LanesState.currentVersion { throw StoreError.newerVersion(state.version) }
            return state
        } catch let error as StoreError {
            throw error
        } catch {
            throw StoreError.unreadable(error.localizedDescription)
        }
    }

    public struct Loaded: Sendable {
        public var state: LanesState
        /// What went wrong, in words for the person; nil when all is well.
        public var problem: String?
        /// True when saving would write over a file Lanes must keep: one from a newer
        /// Lanes, or an unreadable one that couldn't be moved aside.
        public var readOnly: Bool
    }

    /// Loads the accounts for the app. An unreadable file is moved aside (never deleted),
    /// so the next save starts afresh. A file from a newer Lanes stays where it is, for
    /// when Lanes is updated, and nothing is saved over it.
    public func loadOrSetAside() -> Loaded {
        do {
            return Loaded(state: try load(), problem: nil, readOnly: false)
        } catch {
            let reason = Self.sentence((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            if case StoreError.newerVersion = error {
                return Loaded(state: LanesState(), problem: reason + " Until then, Lanes won't change them.", readOnly: true)
            }
            if let kept = SetAside.move(file) {
                for copy in copies?.copies(of: file.lastPathComponent) ?? [] {
                    guard let state = try? Self.load(copy) else { continue }
                    return Loaded(state: state, problem: reason + " Lanes went back to its copy from \(copy.deletingLastPathComponent().lastPathComponent). The damaged file is kept as \(kept.lastPathComponent).",
                                  readOnly: false)
                }
                return Loaded(state: LanesState(), problem: reason + " The file is kept as \(kept.lastPathComponent) in Lanes' folder.",
                              readOnly: false)
            }
            return Loaded(state: LanesState(), problem: reason + " Lanes couldn't move the file aside either, so it won't save changes to your accounts.",
                          readOnly: true)
        }
    }

    static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return trimmed }
        return ".!?".contains(last) ? trimmed : trimmed + "."
    }

    public func save(_ state: LanesState) throws {
        try AppPaths.ensurePrivateDirectory(file.deletingLastPathComponent())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try PrivateFile.write(data, to: file)
    }
}

/// Moves a file Lanes can't read out of the way (never deletes it), so the next save
/// doesn't write over it.
public enum SetAside {
    /// Returns where the file went, or nil if it couldn't be moved.
    public static func move(_ file: URL) -> URL? {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let destination = file.deletingLastPathComponent().appendingPathComponent("\(file.lastPathComponent).unreadable-\(stamp)")
        return (try? FileManager.default.moveItem(at: file, to: destination)) != nil ? destination : nil
    }
}

/// Atomic writes with owner-only permissions.
public enum PrivateFile {
    public static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
