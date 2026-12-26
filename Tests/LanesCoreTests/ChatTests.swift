import Foundation
import Testing
@testable import LanesCore

/// Made-up conversations in the shape Claude Code 2.1.358 saves them.
private struct Conversation {
    var lines: [String] = []
    var last: String?
    var n = 0

    mutating func add(_ type: String, _ message: Any, extra: [String: Any] = [:], parent: String? = nil) -> String {
        n += 1
        let id = "r\(n)"
        var o: [String: Any] = ["type": type, "uuid": id, "timestamp": "2026-12-25T10:00:0\(n % 10).123Z"]
        o["parentUuid"] = parent ?? last ?? NSNull()
        if type == "attachment" { o["attachment"] = message } else { o["message"] = ["role": type, "content": message] }
        o.merge(extra) { $1 }
        lines.append(String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self))
        last = id
        return id
    }
    @discardableResult mutating func say(_ text: String, parent: String? = nil) -> String { add("user", text, parent: parent) }
    @discardableResult mutating func reply(_ text: String) -> String { add("assistant", [["type": "text", "text": text]]) }
    mutating func tool(_ name: String, _ input: [String: Any], result: String = "ok", details: [String: Any]? = nil, failed: Bool = false) {
        let id = "t\(n)"
        _ = add("assistant", [["type": "tool_use", "id": id, "name": name, "input": input]])
        _ = add("user", [["type": "tool_result", "tool_use_id": id, "content": result, "is_error": failed]], extra: details.map { ["toolUseResult": $0] } ?? [:])
    }
    var text: String { lines.joined(separator: "\n") + "\n" }
    func read() -> ChatTranscript {
        let dir = TempDir("chat")
        return ChatTranscript().updated(from: dir.write("c.jsonl", text))
    }
}

private func calls(_ t: ChatTranscript) -> [ToolCall] {
    t.items.compactMap { if case .tool(let c) = $0.body { return c } else { return nil } }
}

@Suite("Reading a conversation for the chat")
struct ChatTranscriptTests {
    @Test func messagesStepsAndResults() throws {
        var c = Conversation()
        c.say("Fix the total")
        c.tool("Read", ["file_path": "/x/cart.ts"])
        c.tool("Bash", ["command": "npm test", "description": "Run the tests"], details: ["stdout": "\u{1b}[32m12 passed\u{1b}[0m", "stderr": ""])
        c.tool("Edit", ["file_path": "/x/cart.ts", "old_string": "a", "new_string": "b"],
               details: ["filePath": "/x/cart.ts", "structuredPatch": [["oldStart": 4, "newStart": 4, "lines": [" x", "-a", "+b", "+c"]]]])
        c.reply("Fixed **it**.")
        let t = c.read()
        #expect(calls(t).map(\.title) == ["Read cart.ts", "Run the tests", "Edited cart.ts"])
        #expect(calls(t).allSatisfy { $0.state == .done })
        #expect(calls(t)[1].output == "12 passed")
        let change = try #require(calls(t)[2].change)
        #expect(change.added == 2 && change.removed == 1)
        #expect(change.lines.map(\.number) == [4, 5, 5, 6])
        let entries = ChatEntry.entries(t.items)
        #expect(entries.count == 3)
        guard case .steps(_, let steps) = entries[1] else { Issue.record("the steps fold into one"); return }
        #expect(ChatEntry.summary(steps) == "Edited cart.ts, ran a command, read a file")
    }

    @Test func whatWasntAllowedIsntAFailure() {
        func step(_ output: String, _ state: ToolCall.State = .failed) -> ToolCall { var call = ToolCall(kind: .command, title: "Run the tests", detail: "npm test"); (call.output, call.state) = (output, state); return call }
        #expect(["You said no.", "It wasn't allowed to run.", "It wasn't allowed to.", "The user doesn't want to proceed with this tool use. The tool use was rejected"].allSatisfy { step($0).wasRefused })
        #expect(!step("Error: exit 1").wasRefused && !step("You said no.", .done).wasRefused)
    }

    @Test func onlyThePersonsOwnWordsShow() {
        var c = Conversation()
        _ = c.add("user", "a note for Claude", extra: ["isMeta": true])
        c.say("<command-name>/effort</command-name><command-args>high</command-args>")
        c.say("<local-command-stdout>Set to high</local-command-stdout>")
        c.say("Hello <system-reminder>secret</system-reminder>")
        c.say("<task-notification>done</task-notification>")
        _ = c.add("user", "a helper's words", extra: ["isSidechain": true])
        c.say("[Request interrupted by user]")
        #expect(c.read().items.map(\.body) == [.command(name: "/effort high", output: "Set to high"),
                                               .user(text: "Hello", images: []), .note(.interrupted)])
    }

    @Test func aMessageTypedWhileClaudeWorksShows() {
        var c = Conversation()
        c.say("Start")
        _ = c.add("attachment", ["type": "queued_command", "prompt": "And the footer", "commandMode": "prompt", "humanTurn": true])
        _ = c.add("attachment", ["type": "queued_command", "prompt": "x", "commandMode": "task-notification", "humanTurn": false])
        #expect(c.read().items.count == 2)
    }

    @Test func goingBackDropsWhatCameAfter() {
        var c = Conversation()
        c.say("One")
        let first = c.reply("First answer")
        c.say("Two")
        c.reply("Second answer")
        c.say("Two, differently", parent: first)
        let texts = c.read().items.map(\.body)
        #expect(texts == [.user(text: "One", images: []), .text("First answer"), .user(text: "Two, differently", images: [])])
    }

    @Test func stepsRunTogetherKeepTheirResults() {
        var c = Conversation()
        c.say("Go")
        let a = c.add("assistant", [["type": "tool_use", "id": "a", "name": "Read", "input": ["file_path": "/x/a"]]])
        let b = c.add("assistant", [["type": "tool_use", "id": "b", "name": "Read", "input": ["file_path": "/x/b"]]])
        _ = c.add("user", [["type": "tool_result", "tool_use_id": "b", "content": "B"]], parent: b)
        _ = c.add("user", [["type": "tool_result", "tool_use_id": "a", "content": "A"]], parent: a)
        c.reply("Done")
        c.say("Thanks")
        let t = c.read()
        #expect(calls(t).map(\.output) == ["A", "B"])
        #expect(t.items.count == 5)
    }

    @Test func readsOnlyWhatWasAddedAndWaitsForWholeLines() {
        var c = Conversation()
        c.say("One")
        let dir = TempDir("chat")
        let file = dir.write("c.jsonl", c.text)
        let first = ChatTranscript().updated(from: file)
        c.reply("Two")
        let whole = c.text
        dir.write("c.jsonl", String(whole.dropLast(20)))
        let half = first.updated(from: file)
        #expect(half.items.count == 1 && half.offset == first.offset)
        dir.write("c.jsonl", whole)
        #expect(half.updated(from: file).items.count == 2)
        dir.write("c.jsonl", Conversation().text + #"{"type":"api-request-blob","message":{"content":"huge"}}"# + "\nnot json\n")
        #expect(half.updated(from: file).items.isEmpty)
    }

    @Test func aVeryLongConversationCanStartFromItsNewestPart() {
        var c = Conversation()
        for n in 0..<400 { c.say("Message \(n)") }
        let dir = TempDir("chat")
        let file = dir.write("c.jsonl", c.text)
        let part = ChatTranscript().updated(from: file, newest: 4_000)
        #expect(part.isPartial && part.items.count > 5 && part.items.count < 60)
        #expect(part.items.last?.body == .user(text: "Message 399", images: []))
        #expect(part.offset == UInt64(c.text.utf8.count))
        c.reply("Done")
        dir.write("c.jsonl", c.text)
        #expect(part.updated(from: file, newest: 4_000).items.count == part.items.count + 1)
        #expect(!ChatTranscript().updated(from: file, newest: 40_000_000).isPartial)
    }

    @Test func aNewFilesLinesAreCountedAsGitDoes() {
        func added(_ text: String) -> Int? { ToolWords.change(["filePath": "/x/a.md", "type": "create", "content": text])?.added }
        #expect(added("one\ntwo\n") == 2 && added("one\ntwo") == 2 && added("one\n\n") == 2 && added("one") == 1)
    }

    @Test func pagesClaudeMadeGetOneCardEach() throws {
        var c = Conversation()
        c.say("Make a page")
        c.tool("Write", ["file_path": "/x/page.html", "content": "v1"], details: ["filePath": "/x/page.html", "type": "create", "content": "v1"])
        c.tool("Write", ["file_path": "/x/page.html", "content": "v2"])
        c.tool("mcp__claude-artifacts__publish_files", ["title": "My page", "files": [["as": "index.html", "path": "/x/page.html"]]],
               result: #"{"url":"https://claude.ai/artifact/2qsPwaBig"}"#)
        c.tool("Write", ["file_path": "/x/code.swift", "content": "let a = 1"])
        c.tool("Artifact", ["title": "Refused"], result: "no", failed: true)
        c.reply("There")
        let cards = ChatEntry.entries(c.read().items).compactMap { if case .artifact(_, let link) = $0 { return link } else { return nil } }
        #expect(cards == [ArtifactLink(title: "My page", path: "/x/page.html", url: URL(string: "https://claude.ai/artifact/2qsPwaBig"))])
    }

    @Test func changedFilesAreJoinedNewestFirst() {
        var c = Conversation()
        c.say("Go")
        for (file, line) in [("a", "1"), ("b", "2"), ("a", "3")] {
            c.tool("Edit", ["file_path": "/x/\(file)", "old_string": "", "new_string": line],
                   details: ["filePath": "/x/\(file)", "structuredPatch": [["oldStart": 1, "newStart": 1, "lines": ["+" + line]]]])
        }
        let files = c.read().items.changedFiles
        #expect(files.map(\.path) == ["/x/a", "/x/b"])
        #expect(files[0].added == 2)
    }
}

@Suite("How the conversation's rows read")
struct ChatRowTests {
    private func call(_ name: String, _ input: [String: Any]) -> ToolCall { ToolWords.call(name, input) }

    @Test func filesAreNamedFromTheSessionsFolder() {
        let folder = "/Users/sam/dev/shop", home = "/Users/sam"
        func short(_ path: String) -> String { ShortPath.short(path, in: folder, home: home) }
        #expect(short("/Users/sam/dev/shop/src/cart.ts") == "src/cart.ts")
        #expect(short("/Users/sam/dev/shop") == "shop")
        #expect(short("/Users/sam/dev/shopping/a.ts") == "~/dev/shopping/a.ts")
        #expect(short("/Users/sam/.claude/CLAUDE.md") == "~/.claude/CLAUDE.md")
        #expect(short("/Users/sam/dev/other/deep/er/a.ts") == "…/er/a.ts")
        #expect(short("/Users/sam/dev/shop/.claude/worktrees/fix/src/cart.ts") == "src/cart.ts")
        #expect(ShortPath.short("/private/tmp/shop/a.ts", in: "/tmp/shop/") == "a.ts")
        #expect(ShortPath.short("/tmp/shop/a.ts", in: "/private/tmp/shop") == "a.ts")
        #expect(ShortPath.short("notes.md", in: nil) == "notes.md")
    }

    @Test func aStepsRowSaysAVerbAndAFileOrPlainWords() {
        let folder = "/x"
        #expect(call("Edit", ["file_path": "/x/src/a.ts"]).line(in: folder) == StepLine(verb: "Edit", chip: "src/a.ts", words: ""))
        #expect(call("Write", ["file_path": "/x/b.ts"]).line(in: folder).verb == "Write")
        #expect(call("Bash", ["command": "npm test", "description": "Run the tests"]).line(in: folder) == StepLine(verb: "", chip: nil, words: "Run the tests"))
        #expect(call("Bash", ["command": "npm test\nnpm run lint"]).line(in: folder) == StepLine(verb: "Run", chip: "npm test", words: ""))
        #expect(call("Grep", ["pattern": "round"]).line(in: folder) == StepLine(verb: "Search", chip: "round", words: ""))
        #expect(call("WebFetch", ["url": "https://www.example.com/a"]).line(in: folder) == StepLine(verb: "Read", chip: "example.com", words: ""))
        #expect(call("mcp__board__list_tasks", [:]).line(in: folder) == StepLine(verb: "", chip: nil, words: "Board: list tasks"))
        #expect(call("Mystery", [:]).line(in: folder).words == "Used Mystery")
        #expect(call("FetchRainClouds", [:]).line(in: folder).words == "Fetch rain clouds")
        #expect(call("SendMessage", ["to": "checker", "message": "Again, please"]).line(in: folder).words == "Wrote to checker")
        #expect(call("ScheduleWakeup", ["delaySeconds": 1200]).line(in: folder).words == "Will carry on in 20m")
        #expect(call("EnterWorktree", [:]).line(in: folder).words == "Moved into its own copy of the project")
        // Housekeeping isn't a step, unless everything shows.
        let own = ["ReadNotifications", "ToolSearch", "ListAgents", "WaitForMcpServers"].map { ChatItem(id: $0, body: .tool(call($0, [:]))) }
        let read = ChatItem(id: "read", body: .tool(call("Read", ["file_path": "/x"])))
        #expect(ChatEntry.shownSteps(own + [read]).map(\.id) == ["read"] && ChatEntry.shownSteps(own + [read], .verbose).count == 5)
        #expect(ChatEntry.entries(own).isEmpty && ChatEntry.summary(own + [read, read]) == "Read a file")
    }

    @Test func toDosAreCountedAndListed() {
        let todos = call("TodoWrite", ["todos": [["content": "Find it", "status": "completed"], ["content": "Fix it", "status": "pending"]]])
        #expect(todos.line(in: nil) == StepLine(verb: "Updated to-dos", chip: nil, words: "2 items"))
        #expect(todos.detail == "- [x] Find it\n- [ ] Fix it")
        #expect(call("TaskUpdate", ["status": "completed"]).title == "Finished a to-do")
    }

    @Test func whatClaudeIsDoingReadsAsUnderWay() {
        #expect(call("Edit", ["file_path": "/x/a.ts"]).doing == "Editing a.ts")
        #expect(call("Bash", ["command": "npm test"]).doing == "Running npm test")
        #expect(call("Bash", ["command": "npm test", "description": "Run the tests"]).doing == "Run the tests")
    }

    @Test func aTurnEndsWithItsLastWords() throws {
        var c = Conversation()
        c.say("Fix it")
        c.reply("Looking")
        c.tool("Read", ["file_path": "/x/a"])
        c.reply("Fixed")
        c.say("Thanks")
        c.say("And again")
        c.reply("Sure")
        let entries = ChatEntry.entries(c.read().items)
        let rows = ChatRow.rows(entries[...], working: false)
        #expect(rows.map(\.gap) == [.first, .afterPerson, .within, .within, .turn, .within, .afterPerson])
        #expect(rows.map { $0.end?.text } == [nil, nil, nil, "Fixed", nil, nil, "Sure"])
        #expect(rows[3].end?.seconds == 4)
        // Still at it: the last turn hasn't come to anything yet.
        #expect(ChatRow.rows(entries[...], working: true).last?.end == nil)
        #expect(ChatRow.rows(entries.suffix(2), working: false).first?.gap == .first)
        #expect(ChatRow.rows([], working: false).isEmpty)
    }

    @Test func onlyALongThinkIsAStep() {
        let items = [ChatItem(id: "a", body: .thinking(seconds: 3)), ChatItem(id: "b", body: .tool(call("Read", ["file_path": "/x"]))),
                     ChatItem(id: "c", body: .thinking(seconds: 95))]
        #expect(ChatEntry.shownSteps(items).map(\.id) == ["b", "c"])
        #expect(ChatEntry.earlierSteps(8) == 0 && ChatEntry.earlierSteps(17) == 12)
    }

    @Test func foldedStepsStillSayWhatsUnderWay() {
        let done = ChatItem(id: "a", body: .tool({ var c = call("Read", ["file_path": "/x"]); c.state = .done; return c }()))
        let one = ChatItem(id: "b", body: .tool(call("Bash", ["command": "ls"]))), two = ChatItem(id: "c", body: .tool(call("Bash", ["command": "pwd"])))
        #expect(ChatEntry.doing([.steps(id: "a", items: [done, one])]) == "Running ls")
        #expect(ChatEntry.doing([.steps(id: "b", items: [one, two])]) == "2 things at once")
        #expect(ChatEntry.doing([.steps(id: "a", items: [done])]) == nil)
        #expect(ChatEntry.doing([.message(ChatItem(id: "u", body: .user(text: "Go", images: [])))]) == nil)
    }

    @Test func filesAddedToAMessageAreTakenOutOfItsWords() {
        let sent = AttachedFiles("@/tmp/a.png @\"/tmp/my shot.png\" what's wrong here? mail me@/x or see @src/cart.ts")
        #expect(sent.files == ["/tmp/a.png", "/tmp/my shot.png"])
        #expect(sent.words == "what's wrong here? mail me@/x or see @src/cart.ts")
        #expect(AttachedFiles("no files").files.isEmpty)
        #expect(AttachedFiles("look\n\n@/a/b.md").words == "look")
    }

    @Test func durations() {
        #expect([0, 45, 60, 134, 3600, 3785].map(ShortDuration.words) == ["0s", "45s", "1m", "2m 14s", "1h", "1h 3m"])
    }
}

@Suite("Markdown in the chat")
struct ChatMarkdownTests {
    @Test func blocks() {
        let text = """
        # Title
        Some *text*
        that goes on.

        - one
          more of one
          - inner
        - [x] done

        1. first
        2. second

        | a | b\\|c |
        |:--|--:|
        | 1 | `x|y` |

        > quoted
        ---
        ```swift
        let a = "# not a heading"

        ```
        """
        let blocks = ChatMarkdown.blocks(text)
        #expect(blocks.count == 7)
        #expect(blocks[0] == .heading(1, "Title"))
        #expect(blocks[1] == .paragraph("Some *text*\nthat goes on."))
        #expect(blocks[2] == .list([.init(depth: 0, text: "one\nmore of one"), .init(depth: 1, text: "inner"), .init(depth: 0, done: true, text: "done"),
                                    .init(depth: 0, number: "1.", text: "first"), .init(depth: 0, number: "2.", text: "second")]))
        #expect(blocks[3] == .table(header: ["a", "b|c"], rows: [["1", "`x|y`"]], alignments: [.leading, .trailing]))
        #expect(blocks[4] == .quote([.paragraph("quoted")]))
        #expect(blocks[5] == .rule)
        #expect(blocks[6] == .code(language: "swift", "let a = \"# not a heading\"\n"))
    }

    @Test func aFenceStillBeingWrittenIsCode() {
        #expect(ChatMarkdown.blocks("```\nabc") == [.code(language: "", "abc")])
        #expect(ChatMarkdown.blocks("a | b") == [.paragraph("a | b")])
        // A row of marks isn't thousands of quotations inside each other, which would end the app.
        #expect(ChatMarkdown.blocks(String(repeating: ">", count: 200_000) + " x").count == 1)
    }

    @Test func codeAndMoreParagraphsInsideAListItem() {
        let blocks = ChatMarkdown.blocks("1. Run it:\n\n   ```sh\n   npm test\n     --watch\n   ```\n2. Then\n\n   more words\n\nAfter")
        #expect(blocks == [.list([.init(depth: 0, number: "1.", text: "Run it:")]), .code(language: "sh", "npm test\n  --watch"),
                           .list([.init(depth: 0, number: "2.", text: "Then\n\nmore words")]), .paragraph("After")])
        #expect(ChatMarkdown.blocks("| a |\n|---|\n| b<br>c |") == [.table(header: ["a"], rows: [["b\nc"]], alignments: [.leading])])
    }

    @Test func mostPiecesDecideTheSideTheyShare() {
        #expect(TextDirection.isRightToLeft(["cart.ts", "تم الإصلاح", "أضفت اختباراً"]))
        #expect(!TextDirection.isRightToLeft(["Fixed", "إصلاح"]))
        #expect(!TextDirection.isRightToLeft(["12", "—"]))
        #expect(TextDirection.reads("$24.50") == nil)
    }

    @Test func arabicReadsFromTheRight() {
        #expect(TextDirection.isRightToLeft("تم إصلاح cart.ts"))
        #expect(TextDirection.isRightToLeft("**1.** `cart.ts` تم إصلاحه"))
        #expect(!TextDirection.isRightToLeft("Fixed إصلاح"))
        #expect(!TextDirection.isRightToLeft("123"))
    }
}

@Suite struct GrowingChatTests {
    /// Word by word, a reply reads as it would all at once.
    @Test func markdownReadAsItGrows() {
        let text = """
        ## Why

        Each line was **rounded** first.

        - One

        - Two
          with more

          and a second paragraph

            ```sh
            npm test

            npm run dev
            ```

        1. First

        Then words, right after.
        ```ts
        const a = 1

        # not a heading
        ```

        > Quoted

        | A | B |
        |---|---|
        | 1 | 2 |

        ---

        مرحباً بك

        The end.
        """
        var growing = GrowingMarkdown()
        for count in 0...text.count {
            let part = String(text.prefix(count))
            #expect(growing.blocks(part) == ChatMarkdown.blocks(part))
        }
        // The next reply starts over.
        #expect(growing.blocks("Another\n\nreply") == ChatMarkdown.blocks("Another\n\nreply"))
    }

    /// Claude Code can write a conversation's file anew; what's added to it is then somewhere else.
    @Test func aRewrittenFileIsReadAgain() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lanes-rewritten-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        func words(_ t: ChatTranscript) -> [String] { t.items.compactMap { if case .user(let text, _) = $0.body { text } else { nil } } }
        var first = Conversation()
        first.say("One"); first.say("Two")
        try Data(first.text.utf8).write(to: file)
        var transcript = ChatTranscript().updated(from: file)
        #expect(words(transcript) == ["One", "Two"])
        first.say("Three")
        try Data(first.text.utf8).write(to: file)
        transcript = transcript.updated(from: file)
        #expect(words(transcript) == ["One", "Two", "Three"])
        // Longer than before, and different from the start.
        var second = Conversation()
        second.say("A first message that's quite a bit longer than all of the others were together, so the file grows")
        second.say("Another long one, to be sure it's longer than what was read"); second.say("Last"); second.say("Really")
        try Data(second.text.utf8).write(to: file)
        #expect(words(transcript.updated(from: file)) == words(ChatTranscript().updated(from: file)))
        #expect(words(transcript.updated(from: file)).count == 4)
        // Cut short, then gone.
        try Data((first.lines[0] + "\n").utf8).write(to: file)
        #expect(words(transcript.updated(from: file)) == ["One"])
        try FileManager.default.removeItem(at: file)
        #expect(words(transcript.updated(from: file)) == ["One", "Two", "Three"])
    }

    // MARK: Lightness

    @Test func longTextLosesOnlyItsMiddleAndNeverHalfACharacter() {
        let plain = String(repeating: "0123456789", count: 3_000)
        #expect(ChatTranscript.clip(plain) == plain.prefix(18_000) + "\n… 6000 characters left out …\n" + plain.suffix(6_000) && ChatTranscript.clip(String(plain.prefix(24_000))) == plain.prefix(24_000))
        let mixed = String(repeating: "مرحبا 👩‍👩‍👧 é\u{301} ", count: 3_000), cut = ChatTranscript.clip(mixed)
        #expect(cut.utf16.count < 24_100 && !cut.contains("\u{FFFD}") && cut.unicodeScalars.starts(with: mixed.unicodeScalars.prefix(10_000)))
        #expect(ChatTranscript.clip((mixed as NSString) as String) == cut)
        #expect("a``` b ```` c".fences == 2 && "``".fences == 0 && "``````".fences == 2)
        #expect("abc".contains(byte: 0x62) && !"abc".contains(byte: 0x7A) && ("مرحبا\u{1B}" as NSString as String).contains(byte: 0x1B))
    }

    @Test func piecesNeverCutACharacter() {
        let text = "aé日👩‍👩‍👧b"
        for n in 0...text.utf8.count {
            let start = text.start(bytes: n), end = text.end(bytes: n)
            #expect(text.unicodeScalars.starts(with: start.unicodeScalars) && text.unicodeScalars.reversed().starts(with: end.unicodeScalars.reversed()))
            #expect((max(0, n - 3)...n).contains(start.utf8.count) && (max(0, n - 3)...n).contains(end.utf8.count))
        }
    }

    /// It says from which item on it's another conversation than before the look.
    @Test func aConversationSaysFromWhereItChanged() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lanes-changed-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        func add(_ lines: [String]) throws {
            let old = (try? Data(contentsOf: file)) ?? Data()
            try (old + Data((lines.joined(separator: "\n") + "\n").utf8)).write(to: file)
        }
        func user(_ id: String, _ text: String, after parent: String) -> String { #"{"type":"user","uuid":"\#(id)","parentUuid":"\#(parent)","message":{"content":"\#(text)"}}"# }
        func says(_ id: String, _ text: String) -> String { #"{"type":"assistant","uuid":"\#(id)","message":{"content":[{"type":"text","text":"\#(text)"}]}}"# }
        try add([user("1", "First", after: "0"), says("2", "One"), user("3", "Second", after: "2"),
                 #"{"type":"assistant","uuid":"4","message":{"content":[{"type":"tool_use","id":"t","name":"Bash","input":{"command":"ls"}}]}}"#])
        var read = ChatTranscript().updated(from: file)
        #expect(read.changedFrom == 0 && read.items.count == 4)
        read = read.updated(from: file)
        #expect(read.changedFrom == 4)
        try add([says("5", "Still at it")])
        read = read.updated(from: file)
        #expect(read.changedFrom == 4 && read.items.count == 5)
        try add([#"{"type":"user","uuid":"6","message":{"content":[{"type":"tool_result","tool_use_id":"t","content":"a b"}]}}"#])
        read = read.updated(from: file)
        #expect(read.changedFrom == 3)
        // Back to the first answer, and on from there.
        try add([user("7", "Another way", after: "2")])
        read = read.updated(from: file)
        #expect(read.changedFrom == 2 && read.items.count == 3)
        try Data((user("1", "Only this", after: "0") + "\n").utf8).write(to: file)
        read = read.updated(from: file)
        #expect(read.changedFrom == 0 && read.items.count == 1)
    }
}
