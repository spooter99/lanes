import AppKit
import Observation
import LanesCore

/// What a project's Overview shows.
enum OverviewTab: String, CaseIterable, Identifiable {
    case chats, context, instructions, memory, scheduled
    var id: String { rawValue }
    var title: String { rawValue.capitalizedFirst }
}

/// What's open about projects anywhere in the window, so that menus and shortcuts can open it too.
@MainActor
@Observable
final class ProjectDesk {
    static let shared = ProjectDesk()
    /// The New project page.
    var making: ProjectDraft?
    /// The project whose settings are open, and the one the window asks about deleting.
    var settings: UUID?
    var deleting: UUID?
    /// A conversation on its way into a project while its agent runs.
    var moving: Move?
    struct Move: Equatable { let chat: UUID, project: UUID }
    /// Chats that show what they changed in their pane, in place of what was said.
    var results: Set<UUID> = []
    /// By project: the chat whose work was just brought in, so it can be taken out again where that was done.
    var brought: [UUID: UUID] = [:]
    /// A conversation with a copy of its own, on its way off the list.
    var leaving: AppModel.Leaving?
    /// Where each project's Overview was left.
    var tabs: [UUID: OverviewTab] = [:]
    let glances = Glances()
    /// To the Trash; tests have their own.
    @ObservationIgnored var trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
}

/// What each of a project's chats is on and last said, read from where it's saved, while a view shows it.
@MainActor
@Observable
final class Glances {
    private(set) var all: [UUID: ChatGlance] = [:]
    private struct Look: Equatable { var size: Int64 = -1, changed = 0, version = -1 }
    @ObservationIgnored private var looks: [UUID: Look] = [:]
    /// How far those at work have been read, so only what's new is.
    @ObservationIgnored private var transcripts: [UUID: ChatTranscript] = [:]
    @ObservationIgnored private var looking: Set<UUID> = []

    subscript(id: UUID) -> ChatGlance? { all[id] }

    /// Looks now and again until the view is gone. Between changes that's one look at each file's date.
    func follow(_ model: AppModel, every seconds: Double = 1.6, _ chats: @escaping @MainActor () -> [SessionRecord]) async {
        while !Task.isCancelled {
            if NSApp.isSeen { await look(chats(), model) }
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
    }

    func look(_ chats: [SessionRecord], _ model: AppModel) async {
        for chat in chats {
            // Several views can show the same one.
            guard !Task.isCancelled else { return }
            guard looking.insert(chat.id).inserted else { continue }
            await look(at: chat, model)
            looking.remove(chat.id)
        }
        let known = Set(model.records.map(\.id))
        for id in all.keys where !known.contains(id) { (all[id], looks[id], transcripts[id]) = (nil, nil, nil) }
    }

    private func look(at record: SessionRecord, _ model: AppModel) async {
        let id = record.id, file = await model.claudeFile(record), open = model.crew.chats[id].flatMap { $0.loaded ? $0 : nil }
        let log = record.isShared || !record.hasClaude ? ChatLog(file: model.paths.chatsDirectory.appendingPathComponent("\(id.uuidString).jsonl")) : nil
        var now = Look(version: open?.version ?? -1)
        for path in [file?.path, open == nil ? log?.file.path : nil].compactMap({ $0 }) {
            var info = stat()
            guard stat(path, &info) == 0 else { continue }
            now.size += Int64(info.st_size)
            now.changed = now.changed &* 31 &+ info.st_mtimespec.tv_nsec &+ info.st_mtimespec.tv_sec
        }
        guard now != looks[id] else { return }
        let said = open?.items, before = transcripts[id] ?? ChatTranscript(), working = model.activity(of: id) == .working
        let (glance, transcript) = await Task.detached(priority: .utility) { () -> (ChatGlance, ChatTranscript?) in
            let transcript = file.map { before.updated(from: $0, newest: 16 << 20) }
            return (ChatGlance((said ?? log?.load() ?? []) + (transcript?.items ?? [])), transcript)
        }.value
        looks[id] = now
        transcripts[id] = working ? transcript : nil
        if all[id] != glance { all[id] = glance }
    }
}
