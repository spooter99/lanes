import Foundation
import LanesCore

/// Keeps what's written and not sent, a moment after the last key and when Lanes quits.
@MainActor
final class DraftKeeper {
    private let file: URL
    private var book: DraftBook
    private var saved: DraftBook
    private var due: Task<Void, Never>?
    /// When the oldest change not saved yet was made: someone who never stops typing is saved too.
    private var waiting: Date?

    init(file: URL) {
        self.file = file
        book = DraftBook.load(file)
        saved = book
        // Lanes 0.10 kept the New session page's words with its settings.
        if let old = UserDefaults.standard.string(forKey: "startDraft") {
            if book.start.isEmpty { book.start.text = old }
            UserDefaults.standard.removeObject(forKey: "startDraft")
        }
        let start = StartDraft.shared
        start.changed = nil
        (start.text, start.files) = (book.start.text, Self.there(book.start.files))
        start.changed = { [weak self] in self?.change { $0.start = Draft(text: start.text, files: start.files.map(\.path)) } }
    }

    /// Puts back what was left in a conversation's box, and keeps what's written there from now on.
    func open(_ chat: ChatStore) {
        let draft = book[chat.id]
        chat.draft = draft.text
        chat.files = Self.there(draft.files)
        chat.comments = draft.comments
        chat.onWriting = { [weak self, id = chat.id] draft in self?.change { $0[id] = draft } }
    }

    /// Something is written there and not sent.
    func has(_ id: UUID) -> Bool { !book[id].isEmpty }

    /// Conversations that were removed take their drafts with them.
    func keepOnly(_ ids: some Sequence<UUID>) { change { $0.keepOnly(ids) } }

    func save() {
        due?.cancel()
        due = nil
        waiting = nil
        guard book != saved else { return }
        do {
            try book.save(to: file)
            saved = book
        } catch { log.error("Drafts couldn't be saved: \(error.localizedDescription)") }
    }

    private func change(_ edit: (inout DraftBook) -> Void) {
        edit(&book)
        guard book != saved else { return }
        due?.cancel()
        let since = waiting ?? Date()
        waiting = since
        let wait = max(0, min(0.8, 8 - Date().timeIntervalSince(since)))
        due = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            if !Task.isCancelled { self?.save() }
        }
    }

    /// The files that are still there.
    private static func there(_ paths: [String]) -> [URL] {
        paths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }
}
