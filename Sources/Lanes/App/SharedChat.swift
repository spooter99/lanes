import Foundation
import LanesCore

/// What was said in a conversation that isn't only Claude's, kept in Lanes' own file as it comes.
@MainActor
final class SharedChat {
    let log: ChatLog
    /// Its own, for good: an address is given out again once a chat is let go.
    let id = UUID()
    private(set) var items: [ChatItem] = []
    /// Goes up with every change, for whoever shows it.
    private(set) var version = 0
    private(set) var loaded = false
    /// Something is new here, or in the program's own words about it: whoever shows it looks again.
    var onNews: (() -> Void)?
    private var places: [String: Int] = [:]
    /// The version each item changed at last.
    private var versions: [Int] = []
    /// By id, in the order they changed.
    private var unsaved: [String] = [], waits: Set<String> = []
    /// Taken back, and in the file maybe.
    private var gone: [String] = []
    /// Steps that go on printing a lot, and were saved with some of it.
    private var printing: Set<String> = []
    /// Those that printed more since. They're saved now and then, when they end, and at the end of the chat.
    private var due: Set<String> = []
    private var saving: Task<Void, Never>?, savingDue: Task<Void, Never>?
    private var loading: Task<[ChatItem], Never>?
    /// A step keeps this much of what it printed; the program has the rest.
    private static let mostOutput = 120_000

    /// Who has the conversation, and since when, as the list of conversations says.
    private let holder: () -> (maker: Maker, since: Date?)?

    init(file: URL, holder: @escaping () -> (maker: Maker, since: Date?)? = { nil }) { (log, self.holder) = (ChatLog(file: file), holder) }

    /// Everyone who reads it asks for it first.
    private var usedAt = Date()
    func isResting(for quiet: TimeInterval) -> Bool { Date().timeIntervalSince(usedAt) > quiet && saving == nil && unsaved.isEmpty && gone.isEmpty && due.isEmpty }

    /// Reads the file once. What came in meanwhile stays after it.
    func load() async {
        usedAt = Date()
        if loaded { return }
        let task = loading ?? Task.detached(priority: .userInitiated) { [log] in log.load() }
        loading = task
        let saved = await task.value
        guard !loaded else { return }
        (loaded, loading) = (true, nil)
        // Lanes was closed since, or fell over: nothing that was under way then goes on, and nobody was taking over.
        let ended = saved.map(\.ended), settled = holder().map { Handover.settled(ended, with: $0.maker, since: $0.since) } ?? ended
        fill(settled + items)
        guard settled != ended else { return }
        gone += Set(ended.map(\.id)).subtracting(settled.map(\.id))
        let before = Dictionary(ended.map { ($0.id, $0) }) { $1 }
        for item in settled where before[item.id] != item && waits.insert(item.id).inserted { unsaved.append(item.id) }
        saveSoon()
    }

    private func fill(_ all: [ChatItem]) {
        (items, places, versions) = ([], [:], [])
        version += 1
        for item in all { place(item) }
        onNews?()
    }

    private func place(_ item: ChatItem) {
        if let index = places[item.id] { (items[index], versions[index]) = (item, version) } else {
            places[item.id] = items.count
            items.append(item)
            versions.append(version)
        }
    }

    func item(_ id: String) -> ChatItem? { places[id].map { items[$0] } }

    /// The first item that changed since that version; how many there are when none has.
    func firstChange(after version: Int) -> Int { versions.firstIndex { $0 > version } ?? items.count }

    func put(_ item: ChatItem) {
        // Its time is when it began: a later version of the same item doesn't move it.
        var item = item
        let before = places[item.id].map { items[$0] }
        item.date = before?.date ?? item.date ?? Date()
        guard before != item else { return }
        version += 1
        place(item)
        changed(item.id, printed: before?.printsOn(as: item) == true)
    }

    /// What its program has of it now, in place of what it had before: nothing here is Lanes' own yet.
    func replace(_ all: [ChatItem]) async {
        guard all != items else { return }
        // A long one is a lot to write.
        let saved = await Task.detached(priority: .userInitiated) { [log] in
            log.remove()
            return (try? log.append(all)) != nil
        }.value
        fill(all)
        unsaved = saved ? [] : items.map(\.id)
        (waits, due) = (Set(unsaved), [])
    }

    /// Takes back what was put there a moment ago: it never went.
    func remove(_ id: String) {
        guard let index = places.removeValue(forKey: id) else { return }
        version += 1
        items.remove(at: index)
        versions.remove(at: index)
        for (key, place) in places where place > index { places[key] = place - 1 }
        for place in index..<versions.count { versions[place] = version }
        if waits.remove(id) != nil { unsaved.removeAll { $0 == id } }
        due.remove(id)
        gone.append(id)
        saveSoon()
        onNews?()
    }

    /// More of what a step printed: the end is what counts, so a very long one loses its middle.
    func add(output: String, to id: String) {
        guard let index = places[id], case .tool(var call) = items[index].body else { return }
        // Taken out while it grows: with a second holder, every line would copy all there is.
        items[index].body = .thinking(seconds: nil)
        call.output += output
        if call.output.utf8.count > Self.mostOutput * 2 { call.output = call.output.start(bytes: Self.mostOutput / 4) + "\n…\n" + call.output.end(bytes: Self.mostOutput * 3 / 4) }
        items[index].body = .tool(call)
        version += 1
        versions[index] = version
        changed(id, printed: call.state == .running)
    }

    /// Its program ended: nothing it had under way goes on.
    func closeSteps() {
        for index in items.indices where items[index].ended != items[index] {
            items[index] = items[index].ended
            version += 1
            versions[index] = version
            changed(items[index].id)
        }
    }

    // MARK: Saving

    /// - Parameter printed: a step that goes on only printed more. Each time it's saved, all it printed is: a long one
    ///   now and then, or an hour of it would fill the disk.
    private func changed(_ id: String, printed: Bool = false) {
        defer { onNews?() }
        if printed, !waits.contains(id), case .tool(let call)? = item(id)?.body, call.output.utf8.count > 8_000, !printing.insert(id).inserted {
            due.insert(id)
            return saveDueLater()
        }
        if !printed { printing.remove(id) }
        due.remove(id)
        if waits.insert(id).inserted { unsaved.append(id) }
        // From the moment an agent has the person's words, this is where they are, and nowhere else.
        if case .user? = item(id)?.body { usedAt = Date(); write() } else { saveSoon() }
    }

    private func saveSoon() {
        usedAt = Date()
        guard saving == nil else { return }
        saving = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self, !Task.isCancelled else { return }
            saving = nil
            write()
        }
    }

    private func saveDueLater() {
        usedAt = Date()
        guard savingDue == nil else { return }
        savingDue = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard let self, !Task.isCancelled else { return }
            savingDue = nil
            writeAll()
        }
    }

    /// Writes what changed since the last time, and comes back once it's there.
    func save() {
        writeAll()
        Self.writer.sync {}
    }

    /// The same without holding up the window: a whole conversation of Claude's, with its pictures, is a lot.
    func saved() async {
        writeAll()
        await withCheckedContinuation { done in Self.writer.async { done.resume() } }
    }

    private func writeAll() {
        for id in due where waits.insert(id).inserted { unsaved.append(id) }
        due = []
        write()
    }

    /// Chats are written one after another, in the order things were said.
    private static let writer = DispatchQueue(label: "lanes.chats", qos: .userInitiated)

    private func write() {
        guard !unsaved.isEmpty || !gone.isEmpty else { return }
        let changed = unsaved.compactMap(item), ids = unsaved, without = gone
        (unsaved, waits, gone) = ([], [], [])
        Self.writer.async { [log, weak self] in
            do { try log.append(changed, without: without) } catch {
                Lanes.log.error("A chat couldn't be saved: \(error.localizedDescription)")
                // With the next thing that's said, then.
                Task { @MainActor in self?.unwritten(ids, without) }
            }
        }
    }

    private func unwritten(_ ids: [String], _ without: [String]) {
        for id in ids where places[id] != nil && waits.insert(id).inserted { unsaved.append(id) }
        gone += without
    }
}

extension ChatItem {
    /// The same once nothing goes on: a step that was under way didn't get to its end.
    var ended: ChatItem {
        guard case .tool(var call) = body, call.state == .running else { return self }
        var item = self
        call.state = .failed
        item.body = .tool(call)
        return item
    }

    /// Whether `next` is this step, still under way, with nothing new but what it printed.
    func printsOn(as next: ChatItem) -> Bool {
        guard case .tool(var call) = body, call.state == .running, case .tool(let later) = next.body else { return false }
        call.output = later.output
        var item = self
        item.body = .tool(call)
        return item == next
    }
}
