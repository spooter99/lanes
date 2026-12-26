import Foundation

/// How the person arranged the list of conversations in the sidebar.
public struct SidebarArrangement: Codable, Equatable, Hashable, Sendable {
    public enum Grouping: String, Codable, CaseIterable, Sendable {
        case account, project
        /// By day, the latest first; or one list from A to Z.
        case none
    }
    public enum Sorting: String, Codable, CaseIterable, Sendable { case lastActive, name }

    public var grouping = Grouping.account
    public var sorting = Sorting.lastActive
    public var runningOnly = false

    public init(grouping: Grouping = .account, sorting: Sorting = .lastActive, runningOnly: Bool = false) {
        (self.grouping, self.sorting, self.runningOnly) = (grouping, sorting, runningOnly)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        grouping = (try? c.decode(Grouping.self, forKey: .grouping)) ?? .account
        sorting = (try? c.decode(Sorting.self, forKey: .sorting)) ?? .lastActive
        runningOnly = (try? c.decode(Bool.self, forKey: .runningOnly)) ?? false
    }

    /// The groups to show, each in order. Pinned conversations come first, in a group of their own,
    /// and aren't repeated below. Every account has a group, even an empty one: that's where its
    /// first conversation starts. (Not while only running ones show.) One that helps beside another, or
    /// that began together with others, comes right under it, whoever's it is.
    public func groups(_ conversations: [ListedConversation], accounts: [UUID], now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> [ConversationGroup] {
        let (heads, followers) = ConversationFamilies.split(conversations.filter { !runningOnly || $0.running })
        let sorted = heads.sorted(by: before)
        let pinned = sorted.filter(\.pinned), rest = sorted.filter { !$0.pinned }
        var out = pinned.isEmpty ? [] : [ConversationGroup(kind: .pinned, title: "Pinned", ids: pinned.map(\.id))]
        switch grouping {
        case .account:
            let byAccount = Dictionary(grouping: rest, by: \.accountId)
            out += accounts.compactMap { account in
                let ids = byAccount[account]?.map(\.id) ?? []
                return ids.isEmpty && runningOnly ? nil : ConversationGroup(kind: .account(account), title: "", ids: ids)
            }
        case .project:
            let byProject = Dictionary(grouping: rest) { Self.project(of: $0.folder) }
            let names = Self.names(of: Array(byProject.keys))
            // Its conversations are in order already, so a project's first one is its latest.
            var projects: [(group: ConversationGroup, latest: Date)] = []
            for (path, all) in byProject {
                let latest = all.map(\.lastActive).max() ?? .distantPast
                projects.append((ConversationGroup(kind: .project(path), title: names[path] ?? path, ids: all.map(\.id)), latest))
            }
            projects.sort { a, b in
                if sorting == .name || a.latest == b.latest { return Self.isBefore(a.group.title, b.group.title) }
                return a.latest > b.latest
            }
            out += projects.map(\.group)
        case .none where sorting == .name:
            if !rest.isEmpty { out.append(ConversationGroup(kind: .all, title: "", ids: rest.map(\.id))) }
        case .none:
            for one in rest {
                let day = ConversationDate.heading(for: one.isShell ? now : one.lastActive, now: now, calendar: calendar, locale: locale)
                if out.last?.kind == .day(day) { out[out.count - 1].ids.append(one.id) } else { out.append(ConversationGroup(kind: .day(day), title: day, ids: [one.id])) }
            }
        }
        return followers.isEmpty ? out : out.map { group in
            var group = group
            group.ids = group.ids.flatMap { [$0] + (followers[$0] ?? []) }
            group.under = Set(group.ids.flatMap { followers[$0] ?? [] })
            return group
        }
    }

    private func before(_ a: ListedConversation, _ b: ListedConversation) -> Bool {
        // Lanes' own shells come and go: after what's kept, or with today's when days divide the list.
        if a.isShell != b.isShell { return grouping == .none && sorting == .lastActive ? a.isShell : b.isShell }
        if sorting == .name || a.isShell, a.title != b.title { return Self.isBefore(a.title, b.title) }
        return (a.lastActive, a.created, a.id.uuidString) > (b.lastActive, b.created, b.id.uuidString)
    }

    private static func isBefore(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }

    /// The project a folder belongs to: a separate copy Claude Code made counts as the project itself.
    public static func project(of folder: String) -> String {
        var path = folder
        if let copy = path.range(of: "/.claude/worktrees/") { path = String(path[..<copy.lowerBound]) }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// Each project by its folder's name, with the folder around it where two have the same one.
    static func names(of projects: [String]) -> [String: String] {
        func last(_ path: String) -> String { path == "/" ? path : (path as NSString).lastPathComponent }
        let same = Dictionary(grouping: projects, by: last)
        return Dictionary(uniqueKeysWithValues: projects.map { path in
            let name = last(path), around = last((path as NSString).deletingLastPathComponent)
            return (path, (same[name]?.count ?? 0) > 1 && !around.isEmpty ? "\(name) (\(around))" : name)
        })
    }
}

/// What the list needs to know about a conversation (or a terminal) to put it in its place.
public struct ListedConversation: Equatable, Sendable {
    public var id: UUID
    public var accountId: UUID
    public var folder: String
    public var title: String
    public var lastActive: Date
    public var created: Date
    public var pinned: Bool
    public var running: Bool
    /// One of Lanes' own shells, which isn't kept.
    public var isShell: Bool
    /// The conversation it was opened from, to help beside it.
    public var beside: UUID?
    /// Shared by those that began at once, with the same task.
    public var together: UUID?

    public init(id: UUID, accountId: UUID, folder: String, title: String, lastActive: Date, created: Date, pinned: Bool = false, running: Bool = false, isShell: Bool = false,
                beside: UUID? = nil, together: UUID? = nil) {
        self.id = id
        self.accountId = accountId
        self.folder = folder
        self.title = title
        self.lastActive = lastActive
        self.created = created
        self.pinned = pinned
        self.running = running
        self.isShell = isShell
        self.beside = beside
        self.together = together
    }
}

/// Which conversations stand under another in the list: the ones that help beside it, and the others that
/// began together with it.
enum ConversationFamilies {
    /// Those that stand by themselves, each as recent as the latest under it; and by them, the ones
    /// under them, oldest first. A pinned one always stands by itself.
    static func split(_ all: [ListedConversation]) -> (heads: [ListedConversation], followers: [UUID: [UUID]]) {
        guard all.contains(where: { $0.beside != nil || $0.together != nil }) else { return (all, [:]) }
        let byId = Dictionary(all.map { ($0.id, $0) }) { first, _ in first }
        let oldest = { (a: ListedConversation, b: ListedConversation) in (a.created, a.id.uuidString) < (b.created, b.id.uuidString) }
        // Of several that began at once, the first one stands for all.
        let firsts = Dictionary(grouping: all.filter { $0.together != nil && $0.beside == nil && !$0.pinned }) { $0.together! }.compactMapValues { $0.min(by: oldest)?.id }
        func above(_ one: ListedConversation) -> UUID? {
            guard !one.pinned else { return nil }
            let up = one.beside ?? one.together.flatMap { firsts[$0] }
            return up == one.id || up.flatMap({ byId[$0] }) == nil ? nil : up
        }
        func head(_ one: ListedConversation) -> UUID {
            var at = one, passed: Set<UUID> = [one.id]
            while let up = above(at), let next = byId[up] {
                // Round in a circle: no saved list should have that, and none may hang Lanes.
                guard passed.insert(up).inserted else { return one.id }
                at = next
            }
            return at.id
        }
        var heads: [ListedConversation] = [], under: [UUID: [ListedConversation]] = [:]
        for one in all {
            let top = head(one)
            if top == one.id { heads.append(one) } else { under[top, default: []].append(one) }
        }
        for index in heads.indices {
            guard let mine = under[heads[index].id] else { continue }
            heads[index].lastActive = max(heads[index].lastActive, mine.map(\.lastActive).max()!)
        }
        return (heads, under.mapValues { $0.sorted(by: oldest).map(\.id) })
    }
}

/// Conversations under one heading.
public struct ConversationGroup: Identifiable, Equatable, Sendable {
    public enum Kind: Hashable, Sendable {
        case pinned
        case account(UUID)
        /// By its folder.
        case project(String)
        case day(String)
        case all
    }

    public let kind: Kind
    /// Empty for an account (its name is the app's to say) and for one long list.
    public let title: String
    public var ids: [UUID]
    /// Those that stand under the one before them: they help beside it, or began together with it.
    public var under: Set<UUID> = []
    public var id: Kind { kind }

    /// The first `most`, and any further down that `keeps` says are worth seeing, so a list stays
    /// short without hiding what's going on. Those under another stay with it.
    public func shortened(to most: Int, keeps: (UUID) -> Bool) -> [UUID] {
        var families: [[UUID]] = []
        for id in ids { if under.contains(id), !families.isEmpty { families[families.count - 1].append(id) } else { families.append([id]) } }
        // One more than the short list isn't worth a "Show 1 more".
        guard families.count > most + 1 else { return ids }
        return families.enumerated().filter { $0.offset < most || $0.element.contains(where: keeps) }.flatMap(\.element)
    }
}

/// Which conversation ⌃Tab goes to: the ones looked at lately first, then the rest by when they
/// were last active.
public struct RecentlyUsed: Equatable, Sendable {
    /// The latest first.
    public private(set) var visited: [UUID] = []

    public init() {}

    public mutating func visit(_ id: UUID) {
        guard visited.first != id else { return }
        visited.removeAll { $0 == id }
        visited.insert(id, at: 0)
        if visited.count > 50 { visited.removeLast() }
    }

    /// `all` in the order to step through: the one that's open is first, so one step goes back to the one before.
    public func order(_ all: [UUID]) -> [UUID] {
        let there = Set(all), known = visited.filter(there.contains), seen = Set(known)
        return known + all.filter { !seen.contains($0) }
    }
}
