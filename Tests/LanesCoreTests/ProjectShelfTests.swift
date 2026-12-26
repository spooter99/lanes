import Foundation
import Testing
@testable import LanesCore

@Suite("Projects: what the chats made, and what they ask") struct ProjectShelfTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func step(_ minute: Double, _ kind: ToolCall.Kind, path: String? = nil, _ change: (inout ToolCall) -> Void = { _ in }) -> ChatItem {
        var call = ToolCall(kind: kind, title: kind.rawValue, detail: path ?? "")
        (call.path, call.state) = (path, .done)
        change(&call)
        return ChatItem(id: UUID().uuidString, date: start.addingTimeInterval(minute * 60), body: .tool(call))
    }

    @Test func whatChatsMadeComesNewestFirstAndOnce() {
        let page = URL(string: "https://claude.ai/artifacts/abc")!
        let made = MadeThing.all(in: [
            step(1, .write, path: "/p/plan.md"), step(2, .write, path: "/p/cart.ts"), step(3, .write, path: "/p/page.html"), step(4, .write, path: "/p/plan.md"),
            step(5, .artifact) { $0.artifact = ArtifactLink(title: "The plan on a page", path: "/p/page.html", url: page) },
            step(6, .sent) { $0.files = [SentFile(path: "/p/cover.png"), SentFile(path: "/p/data.bin")] },
            step(7, .write, path: "/h/projects/-x/memory/note.md"),
            step(8, .write, path: "/p/half.md") { $0.state = .running },
            step(9, .artifact) { $0.artifact = ArtifactLink(title: "Only there", url: URL(string: "https://claude.ai/artifacts/def")!) },
            step(10, .other) { ($0.server, $0.words, $0.output) = ("lanes", "Added Launch plan.md to the project", "Added “Launch plan.md” to the project's files: /l/files/Launch plan.md") },
        ])
        #expect(made.map(\.title) == ["Launch plan.md", "Only there", "cover.png", "The plan on a page", "plan.md"])
        #expect(made[0].link.path == "/l/files/Launch plan.md" && made[3].link.url == page && made[3].link.path == "/p/page.html")
        #expect(made[4].date == start.addingTimeInterval(240))
    }

    @Test func aThingIsNewUntilItsOpenedAndAgainWhenItsMadeAgain() throws {
        var opened = OpenedThings()
        #expect(opened.isNew("/p/plan.md", made: start, now: start.addingTimeInterval(60)))
        opened.open("/p/plan.md", now: start.addingTimeInterval(120))
        #expect(!opened.isNew("/p/plan.md", made: start, now: start.addingTimeInterval(180)))
        #expect(opened.isNew("/p/plan.md", made: start.addingTimeInterval(150), now: start.addingTimeInterval(180)))
        #expect(!opened.isNew("/p/other.md", made: start, now: start.addingTimeInterval(OpenedThings.newFor + 1)))

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lanes-opened-\(UUID().uuidString).json")
        try opened.save(file)
        #expect(OpenedThings.load(file) == opened && OpenedThings.load(file.appendingPathExtension("none")) == OpenedThings())
        // It doesn't grow for ever, and what was opened last stays.
        for i in 0...OpenedThings.most { opened.open("/p/\(i)", now: start.addingTimeInterval(1_000 + Double(i))) }
        #expect(!opened.isNew("/p/\(OpenedThings.most)", made: start, now: start) && opened.isNew("/p/plan.md", made: start, now: start))
    }

    @Test func aChatThatEndsByAskingSaysWhat() {
        #expect(LastWords.ask("The first run is done.\n\nSay go to start the second one (about 4 hours).") == "Say go to start the second one (about 4 hours).")
        #expect(LastWords.ask("I found two ways. **Which one do you want?**\n\n1. Keep the old address\n2. Move everybody over") == "Which one do you want?")
        #expect(LastWords.ask("Left to decide:\n- Should the index go in before the sale?") == "Should the index go in before the sale?")
        #expect(LastWords.ask("انتهيت من الفصل الأول. هل أكمل الباقي؟") == "هل أكمل الباقي؟")
        // Said earlier, or only out of politeness: nobody waits for that.
        #expect(LastWords.ask("Why was it slow? The query ran once per line.\n\nIt's one request now.") == nil)
        #expect(LastWords.ask("All done. Let me know if you need anything else.") == nil)
        #expect(LastWords.ask("Done. Do you have any questions?") == nil)
        #expect(LastWords.ask("Reply 1") == nil && LastWords.ask("Answer sheets are in the files.") == nil)
        #expect(LastWords.ask("Run it:\n```sh\nwhat now?\n```") == nil)

        let asked = ChatItem(id: "1", body: .text("Say go to start.")), yes = ChatItem(id: "2", body: .user(text: "go", images: []))
        #expect(ChatGlance([asked]).asks == "Say go to start." && ChatGlance([asked, yes]).asks == nil && ChatGlance([asked, yes]).said == "Say go to start.")
    }

    @Test func anAgeTakesAsLittleRoomAsItCan() {
        let day = 86_400.0
        let ages: [(seconds: Double, words: String)] = [(-5, "now"), (59, "now"), (60, "1m"), (3_599, "59m"), (3_600, "1h"), (day - 1, "23h"), (day, "1d"), (day * 13, "13d"), (day * 14, "2w"), (day * 70, "2mo"), (day * 800, "2y")]
        for age in ages { #expect(ShortAge.words(start, now: start.addingTimeInterval(age.seconds)) == age.words) }
    }

    @Test func aProjectRemembersThatItsPinned() throws {
        var project = LanesProject(name: "Shop")
        #expect(!project.pinned)
        project.pinned = true
        #expect(try JSONDecoder().decode(LanesProject.self, from: JSONEncoder().encode(project)) == project)
        #expect(try JSONDecoder().decode(LanesProject.self, from: Data(#"{"id":"\#(UUID().uuidString)","name":"From before"}"#.utf8)).pinned == false)
    }

    @Test func aLimitIsSaidOnceItsNear() throws {
        let later = start.addingTimeInterval(3_600), week = start.addingTimeInterval(86_400 * 4)
        func usage(_ five: Double?, _ seven: Double?) -> UsageReport {
            UsageReport(fiveHour: five.map { .init(usedPercent: $0, resetsAt: later) }, sevenDay: seven.map { .init(usedPercent: $0, resetsAt: week) }, updatedAt: start)
        }
        #expect(LimitNotice(nil as UsageReport?, now: start) == nil && LimitNotice(usage(79, 40), now: start) == nil)
        let near = try #require(LimitNotice(usage(30, 84), now: start))
        #expect(near.name == "weekly limit" && near.resetsAt == week && !near.isReached)
        // Both used up: the one that lasts longer. Started over since: nothing.
        #expect(LimitNotice(usage(100, 100), now: start)?.name == "weekly limit" && LimitNotice(usage(100, 84), now: start)?.name == "5-hour limit")
        #expect(LimitNotice(usage(95, 10), now: later.addingTimeInterval(1)) == nil)
        #expect(LimitNotice([MakerLimit(id: "a", name: "Last 5 hours", usedPercent: 12), MakerLimit(id: "b", name: "This week", usedPercent: 91, resetsAt: week)], now: start)?.name == "This week")
        // Closed, it stays closed until it starts over or is used up; whose it is matters.
        let again = try #require(LimitNotice(usage(30, 88), now: start)), reached = try #require(LimitNotice(usage(30, 100), now: start))
        #expect(near.key("a") == again.key("a") && near.key("a") != reached.key("a") && near.key("a") != near.key("b"))
    }
}
