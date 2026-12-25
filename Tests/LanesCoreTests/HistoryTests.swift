import Foundation
import Testing
@testable import LanesCore

@Suite("Every saved conversation")
struct ConversationHistoryTests {
    private func line(_ o: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self) + "\n" }
    private func said(_ text: String, _ extra: [String: Any] = [:]) -> String {
        line(["type": "user", "cwd": "/x/app", "message": ["role": "user", "content": text]].merging(extra) { $1 })
    }

    @Test func namesFoldersAndDates() throws {
        let dir = TempDir("history")
        let a = UUID().uuidString.lowercased(), b = UUID().uuidString.lowercased(), c = UUID().uuidString.lowercased(), d = UUID().uuidString.lowercased()
        // A long conversation: its newest name is at the end, past a stretch that's never read.
        dir.write("projects/-x-app/\(a).jsonl", said("First words") + line(["type": "ai-title", "aiTitle": "Old name"])
            + String(repeating: line(["type": "api-request-blob", "x": String(repeating: "y", count: 900)]), count: 600) + line(["type": "ai-title", "aiTitle": "New name"]))
        dir.write("projects/-x-app/\(b).jsonl", said("<system-reminder>hidden</system-reminder>Fix the header\nand more"))
        dir.write("projects/-x-app/\(c).jsonl", said("From a script", ["entrypoint": "sdk-cli"]))
        dir.write("projects/-x-app/\(d).jsonl", line(["type": "mode", "mode": "x"]))
        dir.write("projects/-x-app/agent-123.jsonl", said("A helper"))
        let history = ConversationHistory().updated(configFolder: dir.url)
        #expect(history.entries.count == 2)
        #expect(history.entries[a]?.title == "New name")
        #expect(history.entries[b]?.title == "Fix the header")
        #expect(history.entries[a]?.folder == "/x/app")
        #expect(history.updated(configFolder: dir.url) == history)
        dir.write("projects/-x-app/\(b).jsonl", said("Fix the header") + line(["type": "custom-title", "customTitle": "My name"]))
        #expect(history.updated(configFolder: dir.url).entries[b]?.title == "My name")
        try FileManager.default.removeItem(at: dir.path("projects/-x-app/\(a).jsonl"))
        #expect(history.updated(configFolder: dir.url).entries[a] == nil)
    }

    @Test func daysUntilClaudeCodeDeletesOne() {
        let now = Date()
        #expect(Retention.daysLeft(lastUsed: now.addingTimeInterval(-27.5 * 86_400), keepDays: 30, now: now) == 2)
        #expect(Retention.daysLeft(lastUsed: now.addingTimeInterval(-40 * 86_400), keepDays: 30, now: now) == 0)
        let dir = TempDir("keep")
        #expect(Retention.ownSetting(accountFolder: dir.url) == nil)
        dir.write("settings.json", #"{"cleanupPeriodDays": 60}"#)
        #expect(Retention.ownSetting(accountFolder: dir.url) == 60)
    }

    @Test func onlyQuietSavedUnheldConversationsSleep() {
        let now = Date(), old = now.addingTimeInterval(-9 * 3600)
        func one(quiet: Bool = true, held: Bool = false, saved: Bool = true, work: Bool = false, last: Date? = nil) -> Sleep.Candidate {
            .init(id: UUID(), quiet: quiet, held: held, saved: saved, hasBackgroundWork: work, lastActive: last ?? old)
        }
        let yes = one()
        let all = [yes, one(quiet: false), one(held: true), one(saved: false), one(work: true), one(last: now)]
        #expect(Sleep.due(all, afterHours: 8, now: now) == [yes.id])
        #expect(Sleep.due(all, afterHours: 0, now: now).isEmpty)
    }
}
