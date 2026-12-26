import Foundation

/// What a Lanes from before the other makers' agents (0.11) doesn't know, and leaves out when it saves the lists
/// both use. It's kept a second time in a file that one never touches, so going back to it for a while costs nothing.
public struct Keepsake: Codable, Equatable, Sendable {
    /// Where one of Claude's conversations belongs, beside its account.
    struct Place: Codable, Equatable, Sendable {
        var project: UUID?, leads = false, resolved = false
        var together: UUID?
        var beside: UUID?, heard: Date?
        /// It may only look: that mustn't be forgotten.
        var onlyLooks: Bool?

        init(_ record: SessionRecord) {
            (project, leads, resolved, together, beside, heard) = (record.project, record.leads, record.resolved, record.together, record.beside, record.heard)
            onlyLooks = record.onlyLooks ? true : nil
        }

        var isEmpty: Bool { project == nil && together == nil && beside == nil && onlyLooks == nil }
    }

    /// By conversation, by schedule (its project), and by maker.
    var chats: [String: Place] = [:], schedules: [String: UUID] = [:], makers: [String: MakerSettings] = [:]

    public init() {}

    public static func load(_ file: URL) -> Keepsake { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Keepsake.self, from: $0) } ?? Keepsake() }

    public func save(to file: URL) throws {
        try AppPaths.ensurePrivateDirectory(file.deletingLastPathComponent())
        try PrivateFile.write(JSONEncoder().encode(self), to: file)
    }

    public mutating func keep(_ records: [SessionRecord]) {
        chats = Dictionary(records.map { ($0.id.uuidString, Place($0)) }.filter { !$0.1.isEmpty }) { first, _ in first }
    }

    public mutating func keep(_ list: [Schedule]) {
        schedules = Dictionary(list.compactMap { one in one.project.map { (one.id.uuidString, $0) } }) { first, _ in first }
    }

    public mutating func keep(_ settings: Preferences) { makers = settings.makers }

    /// Puts back what's missing. What a list still says itself counts.
    public func complete(_ records: [SessionRecord]) -> [SessionRecord] {
        records.map { record in
            guard Place(record).isEmpty, let place = chats[record.id.uuidString] else { return record }
            var record = record
            (record.project, record.leads, record.resolved) = (place.project, place.leads, place.resolved)
            (record.together, record.beside, record.heard, record.onlyLooks) = (place.together, place.beside, place.heard, place.onlyLooks ?? false)
            return record
        }
    }

    public func complete(_ list: [Schedule]) -> [Schedule] {
        list.map { one in
            var one = one
            one.project = one.project ?? schedules[one.id.uuidString]
            return one
        }
    }

    public func complete(_ settings: inout Preferences) { if settings.makers.isEmpty { settings.makers = makers } }
}

extension AppPaths {
    public var keepsakeFile: URL { appSupport.appendingPathComponent("kept-apart.json") }
    /// What's written and not sent in conversations an older Lanes doesn't know: it would take them out of `drafts.json`.
    public var otherDraftsFile: URL { appSupport.appendingPathComponent("drafts-others.json") }
}
