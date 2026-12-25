import Foundation
import Testing
@testable import LanesCore

@Suite("Finding a setting")
struct WordFinderTests {
    @Test func everyWordMustStartAWordOfIt() {
        #expect(WordFinder.score("keep mac", name: "Keep the Mac awake") != nil)
        #expect(WordFinder.score("KÉEP", name: "Keep the Mac awake") != nil)
        #expect(WordFinder.score("wake", name: "Keep the Mac awake") == nil)
        #expect(WordFinder.score("mac sound", name: "Keep the Mac awake") == nil)
        #expect(WordFinder.score("sleeping", name: "Put them to sleep") != nil)
        #expect(WordFinder.score("", name: "Anything") == nil)
    }

    @Test func itsNameCountsForMoreThanItsOtherWords() throws {
        let named = try #require(WordFinder.score("sleep", name: "Put quiet conversations to sleep"))
        let known = try #require(WordFinder.score("sleep", name: "Awake", words: "sleep energy"))
        let begun = try #require(WordFinder.score("sle", name: "Put quiet conversations to sleep"))
        #expect(named > known && named > begun)
    }
}

@Suite("How long Claude worked")
struct WorkTimeTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    @Test func waitingForAnAnswerIsntWork() {
        var work = WorkTime()
        #expect(work.update("idle", at: at(0)) == nil)
        #expect(work.update("working", at: at(10)) == nil)
        #expect(work.update("blocked", at: at(15)) == nil)
        #expect(work.update("working", at: at(615)) == nil)
        #expect(work.update("done", at: at(618)) == 8)
        #expect(work.update("done", at: at(700)) == nil)
    }

    @Test func eachTaskStartsFromNothing() {
        var work = WorkTime()
        _ = work.update("working", at: at(0))
        #expect(work.update("done", at: at(30)) == 30)
        _ = work.update("working", at: at(40))
        #expect(work.update(nil, at: at(42)) == 2)
    }
}

@Suite("What Lanes keeps, in Settings")
struct KeptDataTests {
    @Test func theIndexIsAsBigAsItsFiles() {
        let dir = TempDir("size")
        let file = dir.write("words.db", "12345")
        #expect(ConversationSearch.size(file) == 5)
        dir.write("words.db-wal", "123")
        #expect(ConversationSearch.size(file) == 8)
        ConversationSearch.remove(file)
        #expect(ConversationSearch.size(file) == 0)
    }

    @Test func copiesSayHowManyAndHowNew() throws {
        let dir = TempDir("copies")
        let copies = SafetyCopies(folder: dir.path("copies")), file = dir.write("sessions.json", "[1]")
        #expect(copies.summary.days == 0 && copies.summary.newest == nil)
        copies.save([file], now: Date().addingTimeInterval(-86_400))
        copies.save([file])
        #expect(copies.summary.days == 2)
        #expect(Calendar.current.isDateInToday(try #require(copies.summary.newest)))
    }
}
