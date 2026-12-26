import Foundation
import Testing
@testable import LanesCore

@Suite("Searching what was said")
struct ConversationSearchTests {
    @Test func findsWordsOnceAConversationAndKeepsUp() throws {
        let dir = TempDir("search")
        func save(_ id: String, _ texts: [String]) -> (entry: ConversationHistory.Entry, file: URL) {
            let lines = texts.enumerated().map { i, t in
                String(decoding: try! JSONSerialization.data(withJSONObject: ["type": i % 2 == 0 ? "user" : "assistant", "uuid": "\(id)\(i)",
                    "message": ["content": i % 2 == 0 ? t : [["type": "text", "text": t]]] as [String: Any]]), as: UTF8.self) }
            let file = dir.write("\(id).jsonl", lines.joined(separator: "\n") + "\n")
            return (.init(id: id, title: id, folder: "/x", lastUsed: Date(timeIntervalSince1970: Double(texts.count)), size: lines.joined().count), file)
        }
        let index = try #require(ConversationSearch(file: dir.path("index/search.db")))
        var all = [save("a", ["Fix the checkout total", "The total was rounded twice"]), save("b", ["أصلح المجموع في السلة", "تم"])]
        #expect(index.update(all) == 2)
        #expect(index.update(all) == 0)
        #expect(index.search("total").map(\.conversation) == ["a"])
        #expect(index.search("check").first?.excerpt.contains("«checkout»") == true)
        #expect(index.search("المجموع").first?.byPerson == true)
        #expect(index.search("total NOT \"").count == 0 && index.search("  ").isEmpty)
        all[0] = save("a", ["Fix the checkout total", "Rounded once now", "And the footer"])
        #expect(index.update(all) == 1)
        #expect(index.search("twice").isEmpty && index.search("footer").count == 1)
        let mode = try FileManager.default.attributesOfItem(atPath: dir.path("index/search.db").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }
}

@Suite("Searching what other agents said")
struct AgentSearchTests {
    @Test func findsWhatWasSaidWithThemAndOnlyThePersonsOwnWordsInAHandover() throws {
        let dir = TempDir("search")
        let log = ChatLog(file: dir.path("chats/one.jsonl"))
        let items = [ChatItem(id: "1", date: Date(), body: .user(text: "Look at the discount", images: [])), ChatItem(id: "2", date: Date(), body: .text("The voucher is applied twice"), maker: .codex)]
        try log.append(items)
        let index = try #require(ConversationSearch(file: dir.path("index/search.db")))
        let entry = ConversationHistory.Entry(id: "one", title: "Discount", folder: "/x", lastUsed: Date(timeIntervalSince1970: 5), size: 9)
        #expect(index.update([(entry, log.file)]) { ChatLog(file: $0).load() } == 1)
        #expect(index.search("voucher").first?.conversation == "one" && index.search("voucher").first?.byPerson == false)

        // Claude's own file has the whole of it in front of the message it took over with.
        let told = Handover.message(items, to: .claude, folder: "/x", words: "Now the footer")
        #expect(told.contains("voucher"))
        let line = try JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "u", "cwd": "/x", "message": ["content": told]] as [String: Any])
        let file = dir.write("home/projects/-x/\(UUID().uuidString.lowercased()).jsonl", String(decoding: line, as: UTF8.self) + "\n")
        index.update([(.init(id: "two", title: "", folder: "/x", lastUsed: Date(timeIntervalSince1970: 6), size: 1), file)])
        #expect(index.search("voucher").map(\.conversation) == ["one"] && index.search("footer").map(\.conversation) == ["two"])
        #expect(ConversationHistory().updated(configFolder: dir.path("home")).newestFirst.map(\.title) == ["Now the footer"])
    }
}

@Suite("Scheduled sessions")
struct ScheduleTests {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Amman")!; return c }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }

    @Test func runsOnceWhenItsTimeComes() {
        // 25 December 2026 is a Friday.
        var s = Schedule(accountId: UUID(), folder: "/x", message: "m", createdAt: at(25, 8))
        #expect(!s.isDue(now: at(25, 8, 59), calendar: calendar))
        #expect(s.isDue(now: at(25, 9), calendar: calendar))
        s.lastRun = at(25, 9)
        #expect(!s.isDue(now: at(25, 9, 1), calendar: calendar))
        #expect(!s.isDue(now: at(26, 9, 5), calendar: calendar))
        #expect(s.next(after: at(25, 10), calendar: calendar) == at(28, 9))
        s.isOn = false
        #expect(!s.isDue(now: at(28, 9), calendar: calendar))
    }

    @Test func aTimeLongMissedWaitsForTheNextDay() {
        let s = Schedule(accountId: UUID(), folder: "/x", message: "m", createdAt: at(24, 12))
        #expect(s.isDue(now: at(25, 10, 30), calendar: calendar))
        #expect(!s.isDue(now: at(25, 14), calendar: calendar))
    }

    @Test func inWords() {
        let english = Locale(identifier: "en_US")
        var s = Schedule(accountId: UUID(), folder: "/x", message: "m")
        #expect(s.words(calendar: calendar, locale: english).hasPrefix("Weekdays at 9:00"))
        s.days = [1, 7]
        #expect(s.words(calendar: calendar, locale: english).hasPrefix("Sun, Sat at"))
    }
}

@Suite("Reporting a problem")
struct ProblemReportTests {
    @Test func saysNothingAboutWhoOrWhere() throws {
        let home = URL(fileURLWithPath: "/Users/sam")
        let text = ProblemReport.text(lanes: "0.11.0", claude: "2.1.358", macOS: "27.2", chip: "arm64", facts: [("Accounts", "3"), ("Message shown", "“Fix the Acme invoice” can't start.")],
                                      log: ["opened /Users/sam/projects/secret-plan for sam@example.com with sk-ant-abcdefghijk", "xai-abcdefgh123, AIzaabcdefghijklmnop, Bearer abcdefgh.1", "~/Library/Application Support ok", "from /Users/other/x"], home: home)
        for word in ["sam", "secret", "example.com", "abcdefgh", "other", "Acme"] { #expect(!text.contains(word)) }
        #expect(text.contains("Claude Code 2.1.358") && text.contains("~/Library"))
        #expect(ProblemReport.issueURL(repository: "a/b", body: text)?.host == "github.com")
    }
}
