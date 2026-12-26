import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

/// A program that had conversations before Lanes did.
private final class Before: MakerEngine, @unchecked Sendable {
    let pretend = PretendMaker()
    var list: [MakerConversation]? = [], pasts: [String: MakerPast] = [:]
    private(set) var asked = 0, read: [String] = []
    /// It takes this long to say anything.
    var slow = 0.0

    func open(_ program: MakerProgram, _ start: MakerStart) -> any MakerLink { pretend.open(program, start) }
    func check(_ program: MakerProgram) async -> MakerCheck { await pretend.check(program) }
    func earlier(_ program: MakerProgram) async -> [MakerConversation]? { asked += 1; return list }
    func past(_ conversation: MakerConversation, _ program: MakerProgram) async -> MakerPast {
        read.append(conversation.id)
        if slow > 0 { try? await Task.sleep(nanoseconds: UInt64(slow * 1e9)) }
        return pasts[conversation.id] ?? MakerPast(trouble: .gone)
    }
}

@MainActor
@Suite("Conversations begun outside Lanes", .serialized) struct EarlierTests {
    private let then = Date(timeIntervalSince1970: 1_700_000_000)

    private func open(_ home: TestHome) async throws -> (AppModel, Before) {
        let (model, _) = try await home.openWithMakers(), before = Before()
        model.crew.engine = { $0 == .codex ? before : nil }
        before.list = [MakerConversation(id: "old", title: "An old one", folder: "/nowhere", lastActive: then), MakerConversation(id: "t1", title: "Twice", folder: home.project.path, lastActive: then.addingTimeInterval(60))]
        before.pasts["t1"] = MakerPast(items: said("Why twice?", "It retries.", at: then), isOpenElsewhere: false)
        return (model, before)
    }

    private func said(_ words: String..., at date: Date) -> [ChatItem] {
        words.enumerated().map { n, text in ChatItem(id: "a/\(n)-\(text)", date: date.addingTimeInterval(Double(n)), body: n % 2 == 0 ? .user(text: text, images: []) : .text(text), maker: .codex) }
    }

    private func told(_ model: AppModel, _ id: UUID) async -> [String] {
        await model.allItems(id).compactMap { switch $0.body { case .user(let text, _): "You: " + text; case .text(let text): text; default: nil } }
    }

    @Test func theListIsAskedForOnlyWhenWantedAndNotAgainForAWhile() async throws {
        let home = try TestHome(), (model, before) = try await open(home)
        #expect(before.asked == 0 && model.earlier(of: .codex).isEmpty && model.earlierCount(Maker.codex.lane!) == 0)
        model.readEarlier()
        model.readEarlier()
        try await wait("the list") { model.crew.earlier[.codex]?.readAt != nil }
        #expect(before.asked == 1 && model.earlier(of: .codex).map(\.id) == ["t1", "old"] && model.earlierCount(Maker.codex.lane!) == 2)
        model.readEarlier(.codex)
        #expect(model.crew.earlier[.codex]?.reading == false)
        // It doesn't say this time: what it said before stays, and that's told.
        before.list = nil
        model.readEarlier(.codex, olderThan: 0)
        try await wait("its silence") { model.crew.earlier[.codex]?.silent == true }
        #expect(before.asked == 2 && model.earlier(of: .codex).count == 2)
        // Turned off, it isn't asked.
        model.setMaker(.codex, on: false)
        model.readEarlier(olderThan: 0)
        #expect(model.crew.earlier[.codex]?.reading == false)
        model.prepareToQuit()
    }

    @Test func oneIsReadWithoutOpeningItAndIsThereOnce() async throws {
        let home = try TestHome(), (model, before) = try await open(home)
        model.readEarlier()
        try await wait("the list") { model.earlier(of: .codex).count == 2 }
        model.openEarlier(before.list![1], with: .codex)
        let id = try #require(model.selectedSessions.first)
        #expect(model.earlier(of: .codex).map(\.id) == ["old"] && model.title(of: id) == "Twice" && model.isOnlyRead(id))
        #expect(model.record(id).map(model.lastActive) == then.addingTimeInterval(60))
        await model.lookAtPast(id)
        #expect(await told(model, id) == ["You: Why twice?", "It retries."])
        #expect(before.pretend.links.isEmpty && !model.isRunning(id) && model.crew.pasts[id]?.state == .read)
        // The same one again is the one that's there. Soon after, it isn't read again.
        model.openEarlier(before.list![1], with: .codex)
        await model.lookAtPast(id)
        #expect(model.records.count { $0.threads["codex"] == "t1" } == 1 && before.read == ["t1"])
        // It went on where it was begun, with something taken back there: that shows, nothing twice.
        before.pasts["t1"] = MakerPast(items: said("Why twice?", "It retries, and the server lets it.", "Fix it", "Fixed.", at: then))
        await model.lookAtPast(id, olderThan: 0)
        #expect(await told(model, id) == ["You: Why twice?", "It retries, and the server lets it.", "You: Fix it", "Fixed."])
        #expect(model.crew.pasts[id]?.mayBeOpen == true)
        model.prepareToQuit()
        await model.finishQuitting(limit: 3)

        // Lanes opened again shows it from its own copy, and still knows it only read it.
        let (again, second) = try await home.openWithMakers()
        #expect(again.isOnlyRead(id) && second.links.isEmpty && !again.resumable.contains { $0.id == id })
        #expect(await told(again, id).count == 4)
        again.prepareToQuit()
    }

    @Test func writingCarriesItOnInTheSameThread() async throws {
        let home = try TestHome(), (model, before) = try await open(home)
        model.openEarlier(before.list![1], with: .codex)
        let id = try #require(model.selectedSessions.first)
        await model.lookAtPast(id)
        // More was said there since.
        before.pasts["t1"]!.items = said("Why twice?", "It retries.", "And?", "That's all.", at: then)
        model.crew.pasts[id]?.at = .distantPast
        before.slow = 0.2
        model.sendMessage("Fix it", to: id)
        model.sendMessage("Then test it", to: id)
        try await wait("both answers", seconds: 12) { model.crew.sessions[id]?.chat.items.count == 8 && model.crew.sessions[id]?.state == .ready }
        #expect(before.pretend.links.count == 1 && before.pretend.last.start.conversation == "t1" && before.pretend.last.start.folder == home.project.path)
        #expect(before.pretend.last.heard == [MakerMessage("Fix it"), MakerMessage("Then test it")])
        #expect(await told(model, id).prefix(5) == ["You: Why twice?", "It retries.", "You: And?", "That's all.", "You: Fix it"])
        #expect(!model.isOnlyRead(id) && model.crew.pasts[id] == nil)
        // It's Lanes' now: looking at it doesn't replace what was said here.
        let reads = before.read.count
        await model.lookAtPast(id, olderThan: 0)
        #expect(before.read.count == reads)
        model.prepareToQuit()
    }

    @Test func oneThatsOpenElsewhereOrGoneIsntWrittenTo() async throws {
        let home = try TestHome(), (model, before) = try await open(home)
        before.pasts["t1"]!.isOpenElsewhere = true
        model.openEarlier(before.list![1], with: .codex)
        let id = try #require(model.selectedSessions.first)
        await model.lookAtPast(id)
        #expect(model.crew.pasts[id]?.state == .openElsewhere)
        #expect(await told(model, id).count == 2)
        model.sendMessage("Fix it", to: id)
        try await wait("the words are back") { model.chat(id).draft == "Fix it" }
        #expect(before.pretend.links.isEmpty && model.banner?.contains("open somewhere else") == true && model.isOnlyRead(id))
        // Closed there, it goes.
        before.pasts["t1"]!.isOpenElsewhere = false
        model.crew.pasts[id]?.at = .distantPast
        model.chat(id).draft = ""
        model.sendMessage("Fix it", to: id)
        try await wait("it goes") { before.pretend.links.last?.heard == [MakerMessage("Fix it")] }

        // Its folder is gone: it can be read, and still counts as only read.
        before.list!.append(MakerConversation(id: "t2", title: "Nowhere now", folder: home.url.path + "/gone", lastActive: then))
        before.pasts["t2"] = before.pasts["t1"]
        model.openEarlier(before.list![2], with: .codex)
        let nowhere = try #require(model.selectedSessions.first)
        model.sendMessage("Go on", to: nowhere)
        try await wait("the words are back") { model.chat(nowhere).draft == "Go on" }
        #expect(model.isOnlyRead(nowhere) && model.banner?.contains("isn't there any more") == true && before.pretend.links.count == 1)
        #expect(await told(model, nowhere).count == 2)

        // One its program has lost: said, and nothing new is begun in its name.
        model.openEarlier(before.list![0], with: .codex)
        let gone = try #require(model.selectedSessions.first)
        await model.lookAtPast(gone)
        #expect(model.crew.pasts[gone]?.state == .gone)
        model.sendMessage("Still there?", to: gone)
        try await wait("the words are back") { model.chat(gone).draft == "Still there?" }
        #expect(before.pretend.links.count == 1)
        model.removeFromList(gone)
        #expect(model.record(gone) == nil)
        model.prepareToQuit()
    }

    @Test func anotherAgentTakesOverWithAllOfIt() async throws {
        let home = try TestHome(), (model, before) = try await open(home), grok = PretendMaker()
        model.crew.engine = { $0 == .codex ? before as any MakerEngine : grok }
        before.slow = 0.2
        model.openEarlier(before.list![1], with: .codex)
        let id = try #require(model.selectedSessions.first)
        model.choose(MakerChoice(maker: .grok), for: id)
        model.sendMessage("Your turn", to: id)
        try await wait("Grok has it") { grok.links.last?.heard.isEmpty == false }
        #expect(grok.last.heard[0].text.contains("It retries.") && model.maker(of: id) == .grok && !model.isOnlyRead(id) && before.pretend.links.isEmpty)
        model.prepareToQuit()
    }

    /// Escape while it's read once more before the first message goes.
    @Test func theFirstMessageCanBeTakenBack() async throws {
        let home = try TestHome(), (model, before) = try await open(home)
        before.slow = 0.4
        model.openEarlier(before.list![1], with: .codex)
        let id = try #require(model.selectedSessions.first)
        model.sendMessage("Fix it", to: id)
        #expect(model.activity(of: id) == .working)
        model.interrupt(id)
        #expect(model.chat(id).draft == "Fix it" && model.activity(of: id) == .stopped)
        try await wait("it's read") { model.crew.pasts[id]?.state == .read && !model.crew.opening.contains(id) }
        #expect(before.pretend.links.isEmpty && model.isOnlyRead(id))
        model.sendWritten(id)
        try await wait("it goes") { before.pretend.links.last?.heard == [MakerMessage("Fix it")] }
        #expect(before.pretend.links.count == 1)
        model.prepareToQuit()
    }

    @Test func oneThatCantBeReadIsntHandedOverEmpty() async throws {
        let home = try TestHome(), (model, before) = try await open(home), grok = PretendMaker()
        model.crew.engine = { $0 == .codex ? before as any MakerEngine : grok }
        before.pasts["t1"] = MakerPast(trouble: .failed("Codex didn't answer."))
        model.openEarlier(before.list![1], with: .codex)
        let id = try #require(model.selectedSessions.first)
        model.choose(MakerChoice(maker: .grok), for: id)
        model.sendMessage("Your turn", to: id)
        try await wait("it says so") { model.banner?.contains("couldn't be read") == true && !model.crew.handing.contains(id) }
        #expect(grok.links.isEmpty && model.maker(of: id) == .codex && model.isOnlyRead(id) && model.chat(id).draft == "Your turn" && model.chat(id).next?.maker == .grok)
        model.prepareToQuit()
    }

    /// Written to at once, and given to someone else before that has gone anywhere.
    @Test func changingOnesMindBeforeItWasEvenRead() async throws {
        let home = try TestHome(), (model, before) = try await open(home), grok = PretendMaker()
        model.crew.engine = { $0 == .codex ? before as any MakerEngine : grok }
        before.slow = 0.3
        model.openEarlier(before.list![1], with: .codex)
        let id = try #require(model.selectedSessions.first)
        model.sendMessage("Fix it", to: id)
        model.choose(MakerChoice(maker: .grok), for: id)
        model.sendMessage("Your turn", to: id)
        model.sendMessage("And quickly", to: id)
        // Looking at it again meanwhile doesn't undo what's written down for Grok.
        let looking = Task { while !Task.isCancelled { await model.lookAtPast(id, olderThan: 0); try? await Task.sleep(nanoseconds: 2_000_000) } }
        try await wait("Grok has it all", seconds: 12) { grok.links.last?.heard.count == 2 && [.idle, .unseen].contains(model.activity(of: id)) }
        looking.cancel()
        #expect(before.pretend.links.isEmpty && grok.links.count == 1 && model.maker(of: id) == .grok && !model.isOnlyRead(id) && model.crew.pasts[id] == nil)
        let heard = grok.last.heard[0].text
        #expect(["Person: Why twice?", "It retries.", "Person: Fix it"].allSatisfy { heard.components(separatedBy: $0).count == 2 } && heard.hasSuffix("Your turn") && grok.last.heard[1].text == "And quickly")
        #expect(await told(model, id).filter { $0.hasPrefix("You: ") } == ["You: Why twice?", "You: Fix it", "You: Your turn", "You: And quickly"])
        #expect(model.chat(id).draft.isEmpty && !model.chat(id).hasWaiting)
        model.prepareToQuit()
        await model.finishQuitting(limit: 3)

        // It's Grok's when Lanes opens again, with nothing gone or doubled.
        let (again, _) = try await home.openWithMakers()
        #expect(again.maker(of: id) == .grok && !again.isOnlyRead(id))
        #expect(await told(again, id).filter { $0.hasPrefix("You: ") } == ["You: Why twice?", "You: Fix it", "You: Your turn", "You: And quickly"])
        again.prepareToQuit()
    }

    @Test func aFoldersOwn() {
        let all = [MakerConversation(id: "a", title: "A", folder: "/private/tmp", lastActive: then), MakerConversation(id: "b", title: "B", folder: "/private/tmp/x", lastActive: then)]
        #expect(EarlierPicks.found(all, in: URL(fileURLWithPath: "/tmp", isDirectory: true)).map(\.id) == ["a"] && EarlierPicks.found(all, in: nil).isEmpty)
    }
}
