import Foundation
import Testing
@testable import LanesCore

private let change = FileChange(path: "/x/shop/src/cart.ts", isNew: false, lines: [
    .init(.same, "export function total(lines) {", 12), .init(.removed, "  return lines.reduce(add, 0)", 13),
    .init(.added, "  const sum = lines.reduce(add, 0)", 13), .init(.added, "  return round(sum)", 14), .init(.added, "", 15),
])

@Suite("Comments on changed lines")
struct LineCommentTests {
    @Test func oneCommentIsAPlainSentence() {
        let message = LineComment.message([LineComment(on: change, at: 2, words: " Use cents here. ")], in: "/x/shop")
        #expect(message == """
        A comment on src/cart.ts, line 13:
        > const sum = lines.reduce(add, 0)
        Use cents here.
        """)
    }

    @Test func severalAreNumberedFileByFileAndDownEachFile() {
        let other = FileChange(path: "/elsewhere/notes.md", isNew: true, lines: [.init(.added, "# Notes")])
        let comments = [LineComment(on: change, at: 4, words: "Not needed"), LineComment(on: other, at: 0, words: "A better title"),
                        LineComment(on: change, at: 1, words: "Why did this go?\nIt worked.")]
        #expect(LineComment.message(comments, in: "/x/shop") == """
        3 comments on the changes:

        1. src/cart.ts, line 13 before the change (removed):
           > return lines.reduce(add, 0)
           Why did this go?
           It worked.

        2. src/cart.ts, line 15:
           Not needed

        3. /elsewhere/notes.md:
           > # Notes
           A better title
        """)
    }

    @Test func aMessageOfCommentsIsKnownAgain() {
        let one = LineComment(on: change, at: 2, words: "a"), two = LineComment(on: change, at: 3, words: "b")
        #expect(LineComment.isMessage(LineComment.message([one], in: nil)) && LineComment.isMessage("Do these\n\n" + LineComment.message([one, two], in: nil)))
        #expect(!LineComment.isMessage("There are 3 comments on the changes: read them") && !LineComment.isMessage("Fix it"))
    }

    @Test func aCommentFindsItsLineAgain() {
        let comment = LineComment(on: change, at: 3, words: "x")
        #expect(comment.place(in: change) == 3)
        // Claude changed the file once more: the edits are joined, and what was there keeps its place.
        var more = change
        more.lines += [.init(.gap, ""), .init(.added, "  return round(sum)", 14)]
        #expect(comment.place(in: more) == 3)
        more.lines.removeFirst()
        #expect(comment.place(in: more) == 5)
        // The same words, but taken out: not the line that was meant.
        #expect(comment.place(in: FileChange(path: change.path, isNew: false, lines: [.init(.removed, "  return round(sum)", 14)])) == nil)
    }

    @Test func aHugeLineIsCutShort() {
        let wide = FileChange(path: "/x/a.js", isNew: false, lines: [.init(.added, String(repeating: "a", count: 9_000), 1)])
        #expect(LineComment.message([LineComment(on: wide, at: 0, words: "No")], in: nil).count < 400)
    }
}

@Suite("What was written and not sent")
struct DraftBookTests {
    @Test func survivesQuittingInAPrivateFile() throws {
        let file = TempDir("drafts").url.appendingPathComponent("Lanes/drafts.json"), id = UUID()
        var book = DraftBook()
        book.start = Draft(text: "Begin with this")
        book[id] = Draft(text: "سطر\nand more", files: ["/x/a b.png"], comments: [LineComment(on: change, at: 2, words: "Use cents")])
        try book.save(to: file)
        #expect(DraftBook.load(file) == book)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        // Sent, or emptied: its entry goes, and with the last one the file.
        book[id] = Draft()
        try book.save(to: file)
        #expect(!String(decoding: try Data(contentsOf: file), as: UTF8.self).contains(id.uuidString))
        book.start = Draft()
        try book.save(to: file)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try book.save(to: file)
    }

    @Test func aDamagedFileIsMovedAside() throws {
        let dir = TempDir("drafts"), file = dir.write("drafts.json", "{not json")
        #expect(DraftBook.load(file).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.url.path).contains { $0.hasPrefix("drafts.json.unreadable") })
        // One part that doesn't read (from another Lanes) doesn't take the words with it.
        let odd = dir.write("odd.json", #"{"start":{"text":"kept","comments":[{"words":1}]},"conversations":{}}"#)
        #expect(DraftBook.load(odd).start == Draft(text: "kept"))
    }
}

@Suite("Reading Claude Code's screen")
struct ClaudeScreenTests {
    private let rule = String(repeating: "─", count: 60), edge = String(repeating: "▔", count: 60)

    @Test func whatIsTypedInThePrompt() {
        let above = [ScreenRow("❯ Fix the total"), ScreenRow("⏺ Done."), ScreenRow(rule)], below = [ScreenRow(rule), ScreenRow("  ⏵⏵ auto mode on (shift+tab to cycle)")]
        #expect(PromptLine.typed(in: above + [ScreenRow("❯\u{A0}")] + below) == "")
        #expect(PromptLine.typed(in: above + [ScreenRow("❯\u{A0}Try \"edit <filepath> to…\"", isFaint: true)] + below) == "")
        #expect(PromptLine.typed(in: above + [ScreenRow("❯\u{A0}Fix the total"), ScreenRow("  and the tax")] + below) == "Fix the total\nand the tax")
        #expect(PromptLine.typed(in: above + [ScreenRow("❯\u{A0}Press up to edit queued messages")] + below) == "")
        // A menu instead of the prompt: nothing can be said about it.
        #expect(PromptLine.typed(in: [ScreenRow("❯ Fix the total"), ScreenRow(" ❯ 1. Opus"), ScreenRow(" Enter to confirm · Esc to exit")]) == nil)
        #expect(PromptLine.typed(in: []) == nil)
    }

    @Test func anAnswerOnTheSide() {
        let talk = ["❯ Fix the total", "⏺ Done.", ""], foot = "  c to copy · f to fork · esc to close"
        let screen = talk + [edge, "  /btw which language are we using?", "", "    TypeScript.", "", foot]
        #expect(SideAnswer.read(screen, question: "which language are we using?") == .answer("TypeScript."))
        #expect(SideAnswer.isOpen(screen) && SideAnswer.isOpen(screen + Array(repeating: "", count: 20)))
        #expect(PermissionMode.menuIsOpen(screen: screen), "typing now would press its keys")
        // An answer to something else, or none yet.
        #expect(SideAnswer.read(screen, question: "which colour?") == nil)
        #expect(SideAnswer.read(talk + [edge, "  /btw which colour?", "", "    Answering…"], question: "which colour?") == .waiting)
        #expect(SideAnswer.read(talk + [rule, "❯ ", rule], question: "which colour?") == nil)
        #expect(!SideAnswer.isOpen(talk + [rule, "❯ ", rule]))
        // Longer than the screen: it's read there.
        #expect(SideAnswer.read(talk + [edge, "  /btw all?", "    One", "  ↑/↓ to scroll · c to copy · esc to close"], question: "all?") == .scrolls)
    }

    @Test func aLongQuestionAndEarlierOnesAboveIt() {
        let screen = [String(edge.prefix(44)), "  /btw which language?", "  /btw is the rounding in the cart the same as the one", "  in the refunds?", "    Yes. Both call round() once, at the", "    end.", "",
                      "    - The cart: src/cart.ts, in total()", "    - Refunds use it too", "", "  c to copy · f to fork · x to clear · esc to close"]
        #expect(SideAnswer.read(screen, question: "is the rounding in the cart the same as the one in the refunds?")
            == .answer("Yes. Both call round() once, at the end.\n\n- The cart: src/cart.ts, in total()\n- Refunds use it too"))
    }

    @Test func linesTheTerminalBrokeAreWholeAgain() {
        #expect(SideAnswer.unwrapped(["one two three four", "five six", "eight nine ten"], columns: 24) == "one two three four five six\neight nine ten")
        #expect(SideAnswer.unwrapped(["let a = 1", "let b = 2"], columns: 24) == "let a = 1\nlet b = 2")
    }
}

@Suite("Branches, and how much shows")
struct BranchAndDetailTests {
    @Test func aBranchIsACopyWithItsOwnId() {
        let id = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
        #expect(ClaudeCommands.session(.init(name: "Fix (branch)", start: .branch(of: "abc", conversationId: id), remoteControl: false, settingsJSON: "{}"))
            == ["--resume", "abc", "--fork-session", "--session-id", "6f9619ff-8b86-d011-b42d-00c04fc964ff", "--settings", "{}", "--name", "Fix (branch)"])
        #expect(SessionTitle.branch(of: "Fix the total", taken: []) == "Fix the total (branch)")
        #expect(SessionTitle.branch(of: "Fix the total (branch)", taken: ["Fix the total (branch)", "Fix the total (branch 2)"]) == "Fix the total (branch 3)")
    }

    @Test func theRecordRemembersWhereItBranchedOff() throws {
        var record = SessionRecord(accountId: UUID(), name: "app", folder: "/x", conversationId: "new", remoteControl: true, browserControl: false)
        record.branchOf = "old"
        #expect(try JSONDecoder().decode(SessionRecord.self, from: JSONEncoder().encode(record)).branchOf == "old")
    }

    @Test func eachDetailShowsItsOwnSteps() {
        let todo = ChatItem(id: "a", body: .tool(ToolWords.call("TaskCreate", ["subject": "Test it"]))), read = ChatItem(id: "b", body: .tool(ToolWords.call("Read", ["file_path": "/x"])))
        let thought = ChatItem(id: "c", body: .thinking(seconds: 3)), blink = ChatItem(id: "d", body: .thinking(seconds: 0)), long = ChatItem(id: "e", body: .thinking(seconds: 40))
        let items = [todo, read, thought, blink, long]
        #expect(ChatEntry.shownSteps(items, .summary).map(\.id) == ["b", "e"])
        #expect(ChatEntry.shownSteps(items, .normal).map(\.id) == ["b", "e"])
        #expect(ChatEntry.shownSteps(items, .verbose).map(\.id) == ["a", "b", "c", "e"])
        #expect([Preferences.ChatDetail.summary, .normal, .verbose].map { ChatEntry.earlierSteps(12, $0) } == [12, 7, 0])
        #expect(ChatEntry.earlierSteps(1, .summary) == 1)
        #expect(Preferences.ChatDetail.normal.next.next.next == .normal)
    }
}
