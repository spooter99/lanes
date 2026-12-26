import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

@MainActor
@Suite("What's said with other agents, kept lightly") struct SharedChatTests {
    private func file() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("lanes-chat-\(UUID().uuidString)/chat.jsonl") }
    private func step(_ id: String, _ state: ToolCall.State = .running, _ output: String = "") -> ChatItem {
        var call = ToolCall(kind: .command, title: "Run it", detail: "run")
        (call.state, call.output) = (state, output)
        return ChatItem(id: id, date: Date(timeIntervalSince1970: 10), body: .tool(call), maker: .codex)
    }
    private func size(_ file: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0 }

    /// Some agents tell all of a step again with each line it prints.
    @Test func aStepToldAgainWithEachLineIsntWrittenAgainAndAgain() async throws {
        let file = file(), chat = SharedChat(file: file), start = String(repeating: "x", count: 9_000)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        await chat.load()
        chat.put(ChatItem(id: "1", body: .user(text: "Go", images: [])))
        chat.put(step("2"))
        chat.put(step("2", .running, start))
        try await wait("the first save") { chat.log.load().last == step("2", .running, start) }
        let before = size(file)
        for n in 0..<40 {
            chat.put(step("2", .running, start + "\n\(n)"))
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        // Once more would be too often: what's new is only more of the same.
        #expect(size(file) <= before + 10_000)
        // Anything else that's new about it is saved at once, with all of it.
        var call = ToolCall(kind: .command, title: "Run the rest", detail: "run")
        call.output = start + "\n40"
        chat.put(ChatItem(id: "2", body: .tool(call), maker: .codex))
        try await wait("its new name saved") { chat.log.load().last == chat.items.last }
        chat.put(step("2", .done, "all of it"))
        try await wait("its end saved") { chat.log.load().last == chat.items.last }
    }

    @Test func aChatTakenFromItsProgramAgainIsSavedAsAnyOther() async throws {
        let file = file(), chat = SharedChat(file: file)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        await chat.load()
        chat.put(step("1", .running, "one"))
        await chat.replace([step("1", .done, "one"), step("2", .done)])
        #expect(chat.firstChange(after: chat.version - 1) == 0)
        // It was waiting to be saved when all of it was: what's new of it later still is.
        chat.put(step("1", .done, "one and a half"))
        chat.save()
        #expect(chat.log.load() == chat.items && chat.items.count == 2)
    }

    @Test func whatWasUnderWayIsSavedWhenItsAsked() async throws {
        let file = file(), chat = SharedChat(file: file)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        await chat.load()
        chat.put(step("1"))
        chat.save()
        chat.add(output: "one\n", to: "1")
        chat.add(output: "two\n", to: "1")
        #expect(!chat.isResting(for: -1))
        chat.save()
        #expect(chat.log.load() == chat.items && chat.items == [step("1", .running, "one\ntwo\n")])
        // A lot of it, a moment ago: that isn't written each time, but it is when Lanes quits.
        let more = String(repeating: "three\n", count: 3_000)
        for _ in 0..<2 { chat.add(output: more, to: "1"); chat.save() }
        chat.add(output: "four\n", to: "1")
        #expect(!chat.isResting(for: -1))
        chat.save()
        #expect(chat.log.load() == chat.items)
        chat.closeSteps()
        chat.save()
        #expect(chat.log.load() == [step("1", .failed, "one\ntwo\n" + more + more + "four\n")])
    }

    @Test func aVeryLongOutputLosesItsMiddle() async {
        let chat = SharedChat(file: file())
        chat.put(step("1"))
        chat.add(output: "start\n", to: "1")
        for n in 0..<3_000 { chat.add(output: "é \(n) " + String(repeating: "x", count: 96) + "\n", to: "1") }
        guard case .tool(let call)? = chat.items.first?.body else { Issue.record("no step"); return }
        #expect(call.output.hasPrefix("start\n") && call.output.contains("\n…\n") && call.output.contains("é 2999 ") && call.output.utf8.count < 240_100 && !call.output.contains("\u{FFFD}"))
    }

    @Test func itSaysFromWhereItChanged() async {
        let chat = SharedChat(file: file())
        for n in 0..<5 { chat.put(step("\(n)")) }
        let before = chat.version
        #expect(chat.firstChange(after: before) == 5 && chat.firstChange(after: 0) == 0)
        chat.add(output: "more", to: "3")
        #expect(chat.firstChange(after: before) == 3)
        chat.put(ChatItem(id: "5", body: .text("Done"), maker: .codex))
        #expect(chat.firstChange(after: before) == 3 && chat.firstChange(after: chat.version - 1) == 5)
        let then = chat.version
        chat.remove("1")
        #expect(chat.firstChange(after: then) == 1 && chat.items.count == 5 && chat.item("5")?.body == .text("Done"))
    }

    /// The chat follows its program without asking several times a second whether there's something new.
    @Test func whoShowsItHearsAtOnce() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        let id = try #require(model.startMaker(.codex, folder: home.project, message: "Hello")?.id), store = model.chat(id)
        var looks = 0
        let following = Task { await store.follow({ nil }, shared: { looks += 1; return model.sharedPart(id) }, visible: { true }, opensArtifacts: { false }) }
        defer { following.cancel(); model.prepareToQuit() }
        try await wait("the answer") { store.entries.count == 2 }
        try await Task.sleep(nanoseconds: 600_000_000)
        looks = 0
        try await Task.sleep(nanoseconds: 2_000_000_000)
        #expect(looks <= 3)
        let asked = Date()
        pretend.last.say(.item(ChatItem(id: "late", body: .text("One more thing"))))
        try await wait("what it added") { store.entries.count == 3 }
        #expect(Date().timeIntervalSince(asked) < 0.6 * patience)
    }

    /// Nobody looks at it any more, and its program has ended: it's let go, and read again when it's wanted.
    @Test func whatNobodyLooksAtIsLetGo() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        defer { model.prepareToQuit() }
        let id = try #require(model.startMaker(.codex, folder: home.project, message: "Hello")?.id)
        try await wait("the answer") { model.crew.sessions[id]?.chat.items.count == 2 && model.isQuiet(id) }
        model.crew.rest(after: -1) { _ in false }
        #expect(model.crew.sessions[id] != nil && model.crew.chats[id] != nil)
        model.stop(id)
        try await wait("it closed and saved") { !model.isRunning(id) && model.crew.chats[id]?.isResting(for: -1) == true }
        model.crew.rest(after: -1) { $0 == id }
        #expect(model.crew.chats[id] != nil)
        model.crew.rest(after: -1) { _ in false }
        #expect(model.crew.sessions[id] == nil && model.crew.chats[id] == nil)
        #expect(await model.allItems(id).count == 2)
        model.sendMessage("Go on", to: id)
        try await wait("the next answer") { model.crew.sessions[id]?.chat.items.count == 4 && model.isQuiet(id) }
    }
}
