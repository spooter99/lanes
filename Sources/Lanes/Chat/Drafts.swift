import Foundation
import LanesCore

/// Keeps what's written and not sent, a moment after the last key and when Lanes quits.
@MainActor
final class DraftKeeper {
    private let file: URL, others: URL?
    private var book: DraftBook
    private var saved: DraftBook
    /// What was sent and not seen to arrive when Lanes last ended.
    let left: [UUID: [DraftBook.Sent]]
    /// A conversation that a Lanes from before the other makers doesn't know, so its draft is kept a second time.
    var isApart: (UUID) -> Bool = { _ in false }
    private var due: Task<Void, Never>?
    /// When the oldest change not saved yet was made: someone who never stops typing is saved too.
    private var waiting: Date?

    init(file: URL, others: URL? = nil) {
        (self.file, self.others) = (file, others)
        book = DraftBook.load(file)
        if let others { book.complete(from: DraftBook.load(others)) }
        (saved, left) = (book, book.allSent)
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
        chat.onWriting = { [weak self, id = chat.id] draft, sent in self?.change { ($0[id], $0[sent: id]) = (draft, sent) } }
    }

    func clearSent(_ id: UUID, _ sent: [DraftBook.Sent]) { change { book in book[sent: id] = book[sent: id].filter { !sent.contains($0) } } }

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
            if let others { try book.only(isApart).save(to: others) }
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
