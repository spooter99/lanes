import Foundation
import Testing
@testable import LanesCore

private func ran(_ command: String, _ output: String = "", _ state: ToolCall.State = .done) -> ToolCall {
    var call = ToolCall(kind: .command, title: "Run it", detail: command)
    (call.output, call.state) = (output, state)
    return call
}

@Suite("One task for several agents") struct TogetherTests {
    @Test func testsAreFoundInItsSteps() {
        #expect(TestRun.read(ran("npm test", " Tests  12 passed (12)")) == .passed(12))
        #expect(TestRun.read(ran("npm run test -- cart", "Tests:       2 failed, 10 passed, 12 total", .failed)) == .failed(2))
        #expect(TestRun.read(ran("cd web && npx vitest run", " Test Files  3 passed (3)\n      Tests  41 passed (41)")) == .passed(41))
        #expect(TestRun.read(ran("swift test --filter Cart", "Executed 7 tests, with 0 failures (0 unexpected)")) == .passed(7))
        #expect(TestRun.read(ran("python3 -m pytest -q", "3 failed, 9 passed in 0.31s", .failed)) == .failed(3))
        #expect(TestRun.read(ran("go test ./...", "ok  \tshop/cart\t0.2s")) == .passed(nil))
        #expect(TestRun.read(ran("cargo test", "", .failed)) == .failed(nil))
        // The end of a pipe says nothing about the tests before it, unless what was printed does.
        #expect(TestRun.read(ran("npm test 2>&1 | tail -5", "done")) == .ran)
        #expect(TestRun.read(ran("npm test 2>&1 | tail -5", "1 failed, 4 passed")) == .failed(1))
        #expect(TestRun.read(ran("make test", "0 failed, 8 passed")) == .passed(8))
        for runs in ["CI=1 npx jest --ci", "/bin/zsh -lc 'npm test'", "npm run test:unit", "./gradlew :app:testDebug", "node_modules/.bin/vitest run", "uv run pytest -q", "swift build && swift test"] { #expect(TestRun.read(ran(runs, "5 passed")) == .passed(5), "\(runs)") }
        for other in ["cat src/jest.config.js", "rg pytest", "cat tests/cart.test.ts", "npm run build", "git log --grep=test", "ls test", "npm install vitest-extras"] { #expect(TestRun.read(ran(other, "5 passed")) == nil, "\(other)") }
        #expect(TestRun.read(ran("npm test", "", .running)) == nil)
    }

    @Test func anAnswerSaysHowItEnded() {
        let task = ChatItem(id: "u", body: .user(text: "Add a code", images: [])), tests = ChatItem(id: "t", body: .tool(ran("npm test", "4 passed")))
        let text = ChatItem(id: "a", body: .text("Done. **It works.**"))
        #expect(TogetherAnswer.read([task, tests]).end == nil && TogetherAnswer.read([task]).words == "")
        let done = TogetherAnswer.read([task, text, tests, ChatItem(id: "b", body: .text("All done."))])
        #expect(done.end == .answered && done.words == "All done." && done.tests == .passed(4))
        #expect(TogetherAnswer.read([task, text, ChatItem(id: "n", body: .note(.interrupted))]).end == .interrupted)
        #expect(TogetherAnswer.read([task, ChatItem(id: "n", body: .note(.error("You've hit your limit.")))]).end == .failed("You've hit your limit."))
        // Asked something more: that turn's answer counts, and the tests from before still do.
        let more = TogetherAnswer.read([task, tests, text, ChatItem(id: "u2", body: .user(text: "And the docs", images: [])), ChatItem(id: "c", body: .text("Written."))])
        #expect(more.words == "Written." && more.tests == .passed(4))
    }

    @Test func theFirstLinesAreInPlainWords() {
        let text = "## Done\n\nThe **total** is in [`cart.ts`](src/cart.ts).\n\n```ts\nconst a = 1\n```\n\n| A | B |\n|:--|--:|\n\n- one\n- two"
        #expect(TogetherAnswer.firstLines(text) == "Done\nThe total is in cart.ts.\n• one\n• two")
        let long = TogetherAnswer.firstLines(String(repeating: "word ", count: 200), most: 40)
        #expect(long.count <= 41 && long.hasSuffix("word…"))
    }

    @Test func filesMostOfThemChangedComeFirst() {
        let a = UUID(), b = UUID(), c = UUID()
        let shared = SharedFile.all([(a, ["z.ts", "cart.ts"]), (b, ["cart.ts", "b.ts"]), (c, ["cart.ts", "b.ts"])])
        #expect(shared.map(\.path) == ["cart.ts", "b.ts", "z.ts"] && shared[0].seats == [a, b, c] && shared[1].seats == [b, c])
    }

    @Test func aSeatsClockLeavesOutTheWaiting() {
        var seat = TogetherRun.Seat(id: UUID(), pick: AgentPick(maker: .codex))
        let start = Date(timeIntervalSince1970: 1_000)
        #expect(!seat.hasBegun)
        seat.begin(at: start)
        seat.pause(at: start + 10)
        seat.begin(at: start + 60)
        seat.finish(.answered, at: start + 75)
        #expect(seat.took == 25 && seat.end == .answered && seat.since == nil)
        // More to do: it's open again until that's done.
        seat.begin(at: start + 100)
        #expect(seat.end == nil && seat.hasBegun)
        // Lanes stopped meanwhile: the time until it opens again isn't work.
        var run = TogetherRun(task: "x", folder: "/p", place: .copies, seats: [seat])
        run.wakeUp()
        #expect(run.seats[0].took == 25 && run.seats[0].since == nil && run.seats[0].hasBegun && run.seats[0].end == nil)
    }

    @Test func whatIsRememberedSurvivesANewerLanes() throws {
        let dir = TempDir("together"), file = dir.url.appendingPathComponent("together.json")
        var book = TogetherBook()
        let codex = AgentPick(maker: .codex, model: "sol", effort: "high", mode: "plan"), claude = AgentPick(maker: .claude, account: UUID(), model: "opus")
        book.remember([codex], in: "/p")
        book.remember([claude, codex], in: "/p")
        // One and several are remembered apart, and a mode is for one task alone.
        #expect(book.last["/p"]?.one == AgentPick(maker: .codex, model: "sol", effort: "high") && book.last["/p"]?.several.count == 2 && book.last["/p"]?.several.contains { $0.mode != nil } == false)
        book.runs = [TogetherRun(task: "One", folder: "/p", place: .copies, seats: [.init(id: UUID(), pick: codex)]), TogetherRun(task: "Two", folder: "/p", place: .answers, seats: [])]
        try book.save(to: file)
        #expect(TogetherBook.load(file) == book)
        let odd = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "\"place\":\"answers\"", with: "\"place\":\"orbit\"")
        try Data(odd.utf8).write(to: file)
        #expect(TogetherBook.load(file).runs.map(\.task) == ["One"] && TogetherBook.load(file).last.count == 1)
        for n in 0..<100 { book.remember([codex], in: "/other/\(n)", at: Date().addingTimeInterval(Double(n))) }
        #expect(book.last.count == 80 && book.last["/p"] == nil && book.last["/other/99"] != nil)
    }

    @Test func aCopyCountsAsItsProject() {
        #expect(CopyFolder.project(of: "/p/shop/.claude/worktrees/codex-fix-1a2b") == "/p/shop")
        #expect(CopyFolder.project(of: "/p/shop/.claude/worktrees/codex-fix-1a2b/web/app") == "/p/shop/web/app")
        #expect(CopyFolder.project(of: "/p/shop") == "/p/shop")
    }

    @Test func theOthersWorkIsWrittenDownForOneOfThem() {
        var answer = TogetherAnswer()
        (answer.words, answer.tests) = ("I kept it small.\n\n```\nx\n```", .passed(12))
        let change = FileChange(path: "/c/cart.ts", isNew: false, lines: [.init(.same, "a", 1), .init(.removed, "b", 2), .init(.added, "```", 2)])
        let other = TogetherWords.Other(name: "Codex", answer: answer, changes: [("cart.ts", 1, 1, change)])
        let words = TogetherWords.mix([other, .init(name: "Grok", answer: TogetherAnswer(), changes: [])], changesFiles: true)
        #expect(words.contains("Codex (1 file, +1 −1, 12 tests passed):\n> I kept it small.") && words.contains("Grok:\n> It gave no answer.") && words.contains("take the best of each"))
        let report = TogetherWords.report(other, task: "Add a code")
        #expect(report.contains("> Add a code") && report.contains("### cart.ts (+1 −1)") && report.contains("````diff\n a\n-b\n+```\n````"))
        let sort = TogetherWords.sortOut([.init(path: "cart.ts", why: .changedToo), .init(path: "old.ts", why: .missing)])
        #expect(sort.contains("- cart.ts") && sort.contains("Gone from the project now: old.ts") && sort.contains("Only change files in your copy"))
    }
}

@Suite("Putting two versions together") struct TogetherCopyTests {
    @Test func aResultThatDidntFitIsKeptOnceItsAgentPutBothTogether() async throws {
        let project = try GitProject(), copy = try await project.make()
        project.put("web/cart.ts", "export const total = 2 // the agent\n", in: copy.root)
        project.put("new.txt", "theirs\n", in: copy.root)
        project.put("web/cart.ts", "export const total = 3 // the person\n")
        project.put("new.txt", "mine\n")
        func blocked(_ seen: ProjectCopy.Seen? = nil) async throws -> [String] {
            do { _ = try await ProjectCopy.keep(copy, knowing: seen, environment: project.environment); return [] } catch ProjectCopy.Problem.inTheWay(let files) { return files.map(\.path) }
        }
        #expect(try await blocked() == ["new.txt", "web/cart.ts"])
        let seen = ProjectCopy.Seen(["new.txt", "web/cart.ts"], in: project.top, copy: copy.root)
        // Asked, and nothing done yet: the person's version isn't written over.
        #expect(try await blocked(seen) == ["new.txt", "web/cart.ts"])
        project.put("web/cart.ts", "export const total = 5 // both\n", in: copy.root)
        #expect(try await blocked(seen) == ["new.txt"])
        project.put("new.txt", "mine and theirs\n", in: copy.root)
        // The person changed theirs again since: what the agent has doesn't have that in it.
        project.put("web/cart.ts", "export const total = 4 // the person, later\n")
        #expect(try await blocked(seen) == ["web/cart.ts"])
        project.put("web/cart.ts", "export const total = 3 // the person\n")
        let kept = try await ProjectCopy.keep(copy, knowing: seen, environment: project.environment)
        #expect(project.text("web/cart.ts") == "export const total = 5 // both\n" && project.text("new.txt") == "mine and theirs\n")
        try await ProjectCopy.undo(kept, environment: project.environment)
        #expect(project.text("web/cart.ts") == "export const total = 3 // the person\n" && project.text("new.txt") == "mine\n")
    }

    @Test func aCopyClaudeCodeMadeIsLookedAfterLikeLanesOwn() async throws {
        let project = try GitProject(), root = project.top + "/.claude/worktrees/claude-fix-1a2b"
        project.git("worktree", "add", "-q", "-b", "worktree-claude-fix-1a2b", root, "HEAD")
        let url = URL(fileURLWithPath: root, isDirectory: true)
        let copy = try await ProjectCopy.claim(at: url, project: project.url, environment: project.environment)
        #expect(try await ProjectCopy.claim(at: url, project: project.url, environment: project.environment) == copy)
        project.put("a.txt", "changed\n", in: root)
        #expect(try await ProjectCopy.losses(of: copy, environment: project.environment) == [.files(["a.txt"])])
        await #expect(throws: ProjectCopy.Problem.wouldLose([.files(["a.txt"])])) { try await ProjectCopy.remove(copy, environment: project.environment) }
        _ = try await ProjectCopy.keep(copy, environment: project.environment)
        // Kept: nothing is lost with it any more.
        #expect(try await ProjectCopy.losses(of: copy, environment: project.environment).isEmpty)
        try await ProjectCopy.remove(copy, environment: project.environment)
        #expect(!FileManager.default.fileExists(atPath: root) && project.text("a.txt") == "changed\n")
        #expect(project.git("branch", "--list", "worktree-*").isEmpty)
    }
}
