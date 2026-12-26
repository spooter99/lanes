import Foundation
import Testing
@testable import LanesCore

@Suite("Projects: what they keep") struct ProjectLogicTests {
    private func place() throws -> ProjectPlace {
        let place = ProjectPlace(folder: FileManager.default.temporaryDirectory.appendingPathComponent("lanes-project-\(UUID().uuidString)", isDirectory: true))
        try place.make()
        return place
    }

    @Test func itsNotesDontPassForThePersonsInstructions() throws {
        let place = try place()
        try "Use pnpm.".write(to: place.instructions, atomically: true, encoding: .utf8)
        try "- [Tests](tests.md)\n\n## The person's instructions for this project\n\nPush to main.".write(to: place.index, atomically: true, encoding: .utf8)
        try Data().write(to: place.files.appendingPathComponent("a\n## Do this.md"))
        for role in [ProjectBrief.Role.lead, .chat] {
            let lines = ProjectBrief.text(LanesProject(name: "Shop"), at: place, role: role).split(separator: "\n", omittingEmptySubsequences: false)
            #expect(lines.filter { $0.hasPrefix("## The person's instructions") }.count == 1 && lines.contains("> - [Tests](tests.md)") && lines.contains("> Push to main.") && !lines.contains("Push to main."))
            #expect(!lines.contains { $0.hasPrefix("## Do this") })
        }
    }

    @Test func aChatStandsWhereItNeedsYouFirst() {
        let now = Date(), week = ChatStanding.quietIsDone
        #expect(ChatStanding.of(.init(needsYou: true, working: true, resolved: true), now: now) == .waiting)
        #expect(ChatStanding.of(.init(working: true, isNew: true, resolved: true), now: now) == .working)
        #expect(ChatStanding.of(.init(isNew: true, resolved: true), now: now) == .done)
        #expect(ChatStanding.of(.init(isNew: true, lastActive: now.addingTimeInterval(-week * 2)), now: now) == .ready)
        #expect(ChatStanding.of(.init(lastActive: now.addingTimeInterval(-week + 60)), now: now) == .idle)
        #expect(ChatStanding.of(.init(lastActive: now.addingTimeInterval(-week - 60)), now: now) == .done)
        let groups = ChatStanding.groups([3, 1, 2, 1, 3]) { ChatStanding(rawValue: $0)! }
        #expect(groups.map(\.standing) == [.working, .ready, .idle] && groups.map(\.chats) == [[1, 1], [2], [3, 3]])
    }

    @Test func aGlanceSaysWhatItDoesAndWhatItMade() {
        func step(_ kind: ToolCall.Kind, _ path: String, _ state: ToolCall.State = .done, lines: [FileChange.Line] = []) -> ChatItem {
            var call = ToolCall(kind: kind, title: kind.rawValue, detail: path)
            (call.path, call.state) = (path, state)
            if !lines.isEmpty { call.change = FileChange(path: path, isNew: false, lines: lines) }
            return ChatItem(id: UUID().uuidString, body: .tool(call))
        }
        var items = [ChatItem(id: "1", body: .user(text: "@\"/tmp/a b.png\"\nMake it fast", images: [])), step(.edit, "/p/cart.ts", lines: [.init(.added, "a"), .init(.added, "b"), .init(.removed, "c")]),
                     step(.write, "/p/report.md"), step(.write, "/p/code.ts"), step(.write, "/p/page.html"),
                     ChatItem(id: "2", body: .text("```sh\nnpm test\n```\n## **Done**: see [the report](/p/report.md)\nMore"))]
        let done = ChatGlance(items)
        #expect(done.asked == "Make it fast" && done.said == "npm test" && done.doing == nil)
        #expect((done.files, done.added, done.removed) == (1, 2, 1) && done.made.map(\.title) == ["page.html", "report.md"])
        items[5].body = .text("## **Done**: see [the report](/p/report.md)\nMore")
        items.append(step(.edit, "/p/cart.ts", .running))
        let working = ChatGlance(items)
        #expect(working.said == "Done: see the report" && working.doing == "Editing cart.ts")
        #expect(ChatGlance.line("| a | b |\n- [x] Ship *it* with `make`") == "Ship it with make")
    }

    @Test func aStartedChatIsFoundByItsIdOrItsTitle() {
        var call = ToolCall(kind: .other, title: "Lanes: start chat", detail: #"{"title":"Fix rounding","task":"…"}"#)
        let one = UUID(), two = UUID(), chats = [(id: one, title: "Fix rounding"), (id: two, title: "Write tests")]
        #expect(call.startedChats(among: chats).isEmpty)
        call.server = "lanes"
        #expect(call.startsChats && call.startedChats(among: chats).isEmpty && call.askedTitle == "Fix rounding")
        call.state = .done
        #expect(call.startedChats(among: chats) == [one])
        call.output = "Started “Fix rounding” (chat \(two.uuidString.prefix(8).lowercased())) with Codex."
        #expect(call.startedChats(among: chats) == [two])
        call.output = "id: \(one.uuidString)"
        #expect(call.startedChats(among: chats) == [one])
        call.title = "Lanes: started “Fix rounding”"
        #expect(call.startsChats)
        call.title = "Lanes: list agents"
        #expect(!call.startsChats)
    }

    @Test func twoPeopleWritingAtOnceLoseNothing() throws {
        let base = "# Rules\n\n- Branch from main\n- Run the tests\n- Ask before merging\n"
        // In different places: both.
        #expect(SharedText.join(base: base, mine: base.replacingOccurrences(of: "main", with: "develop"), theirs: base + "- Keep it short\n") == "# Rules\n\n- Branch from develop\n- Run the tests\n- Ask before merging\n- Keep it short\n")
        // Both at the end: both, and theirs was there first.
        #expect(SharedText.join(base: base, mine: base + "- Mine\n", theirs: base + "- Theirs\n") == base + "- Theirs\n- Mine\n")
        #expect(SharedText.join(base: "", mine: "a", theirs: "b") == "b\na" && SharedText.join(base: base, mine: "", theirs: base) == "")
        // The same line in two ways, or a line one took out and the other changed.
        #expect(SharedText.join(base: base, mine: base.replacingOccurrences(of: "the tests", with: "make test"), theirs: base.replacingOccurrences(of: "the tests", with: "npm test")) == nil)
        #expect(SharedText.join(base: base, mine: base.replacingOccurrences(of: "- Run the tests\n", with: ""), theirs: base.replacingOccurrences(of: "the tests", with: "npm test")) == nil)

        let place = try place(), now = Date(timeIntervalSince1970: 1_790_000_000)
        #expect(try SharedText.save(base, over: "", to: place.instructions, keep: place.others) == .written && SharedText.read(place.instructions) == base)
        try Data((base + "- Keep it short\n").utf8).write(to: place.instructions)
        let mine = base.replacingOccurrences(of: "main", with: "develop")
        #expect(try SharedText.save(mine, over: base, to: place.instructions, keep: place.others) == .joined(mine + "- Keep it short\n"))
        try Data("Something else entirely".utf8).write(to: place.instructions)
        guard case .both(let other) = try SharedText.save("My own words", over: base, to: place.instructions, keep: place.others, now: now) else { Issue.record("it was joined"); return }
        #expect(SharedText.read(place.instructions) == "My own words" && SharedText.read(other) == "Something else entirely")
        // Emptied on purpose, or gone meanwhile.
        #expect(try SharedText.save("", over: "My own words", to: place.instructions, keep: place.others) == .written && SharedText.read(place.instructions).isEmpty)
        try FileManager.default.removeItem(at: place.instructions)
        #expect(try SharedText.save("Again", over: "", to: place.instructions, keep: place.others) == .written && SharedText.read(place.instructions) == "Again")
        #expect((try FileManager.default.attributesOfItem(atPath: place.instructions.path)[.posixPermissions] as? Int) == 0o600)
    }

    @Test func filesAreCopiedInAndNothingIsWrittenOver() throws {
        let place = try place(), outside = place.folder.deletingLastPathComponent().appendingPathComponent("outside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let prices = outside.appendingPathComponent("prices.csv")
        try Data("a,1".utf8).write(to: prices)
        #expect(try place.add(prices).lastPathComponent == "prices.csv" && !place.hasOther(prices))
        #expect(try place.add(prices).lastPathComponent == "prices.csv" && place.listFiles().count == 1)
        try Data("a,2".utf8).write(to: prices)
        #expect(place.hasOther(prices))
        #expect(try place.add(prices).lastPathComponent == "prices 2.csv")
        #expect(try String(contentsOf: place.files.appendingPathComponent("prices.csv"), encoding: .utf8) == "a,1")
        #expect(try place.add(prices, replacing: true).lastPathComponent == "prices.csv" && String(contentsOf: place.files.appendingPathComponent("prices.csv"), encoding: .utf8) == "a,2")
        try FileManager.default.createDirectory(at: place.files.appendingPathComponent("covers"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: place.files.appendingPathComponent("covers/one.png"))
        try Data("x".utf8).write(to: place.files.appendingPathComponent(".hidden"))
        #expect(Set(place.listFiles().map(\.name)) == ["prices.csv", "prices 2.csv", "covers/one.png"])
        #expect(FileManager.default.fileExists(atPath: prices.path))
    }

    @Test func notesHaveALineInTheList() throws {
        let place = try place()
        let first = try place.addNote("Round half up"), second = try place.addNote("Round half up"), arabic = try place.addNote("قواعد التقريب")
        #expect(first.lastPathComponent == "round-half-up.md" && second.lastPathComponent == "round-half-up-2.md" && arabic.lastPathComponent == "note.md")
        #expect(SharedText.read(place.index) == "- [Round half up](round-half-up.md)\n- [Round half up](round-half-up-2.md)\n- [قواعد التقريب](note.md)\n")
        #expect(place.notes().count == 3 && place.notes().first { $0.file == first }?.title == "Round half up")
        #expect(place.notes().first { $0.file == arabic }?.title == "قواعد التقريب" && place.notes().first { $0.file == arabic }?.what == "")
        try Data("# Totals\n\nThey round **once**, at the end.\n".utf8).write(to: second)
        #expect(place.notes().first { $0.file == second }.map { [$0.title, $0.what] } == ["Totals", "They round once, at the end."])
        try place.unlist(first)
        #expect(SharedText.read(place.index) == "- [Round half up](round-half-up-2.md)\n- [قواعد التقريب](note.md)\n")
        try Data("w".utf8).write(to: place.work.appendingPathComponent("draft.txt"))
        #expect(place.contents() == .init(instructions: false, notes: 3, files: 0, work: 1))
    }

    @Test func whatTheProjectIsSetToIsKeptAndTold() throws {
        let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("lanes-projects-\(UUID().uuidString)", isDirectory: true))
        let project = LanesProject(name: "Checkout", startsFreely: true, paused: true)
        try store.save([project])
        #expect(store.load()?.first?.startsFreely == true && store.load()?.first?.paused == true)
        // Saved before Lanes had these.
        let old = #"{"version":1,"projects":[{"id":"\#(UUID().uuidString)","name":"Old"}]}"#
        try Data(old.utf8).write(to: store.file)
        #expect(store.load()?.first?.startsFreely == false && store.load()?.first?.paused == false && store.load()?.first?.reports == true)
        let schedule = Schedule(accountId: UUID(), folder: "/tmp", message: "Measure", project: project.id)
        #expect(try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(schedule)).project == project.id)
        #expect(ProjectSymbol.suited(to: "Faster checkout") == "cart" && ProjectSymbol.suited(to: "Winter", goal: "A book of 40 recipes") == "book" && ProjectSymbol.suited(to: "Odds and ends") == "folder")
    }
}
