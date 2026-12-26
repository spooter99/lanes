import Foundation
import Testing
@testable import LanesCore

@Suite("The sidebar's groups and order")
struct SidebarArrangementTests {
    private let work = UUID(), home = UUID()
    private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    private let locale = Locale(identifier: "en_US")
    /// Wednesday 18 November 2026, 15:00.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 15))! }

    private func one(_ title: String, _ account: UUID, _ folder: String = "/p/shop", hours: Double, pinned: Bool = false, running: Bool = false, shell: Bool = false) -> ListedConversation {
        ListedConversation(id: UUID(), accountId: account, folder: folder, title: title, lastActive: now.addingTimeInterval(-hours * 3600), created: now, pinned: pinned, running: running, isShell: shell)
    }

    private func shown(_ how: SidebarArrangement, _ all: [ListedConversation], accounts: [UUID]? = nil) -> [String] {
        how.groups(all, accounts: accounts ?? [work, home], now: now, calendar: calendar, locale: locale).map { group in
            let name = if case .account(let id) = group.kind { id == work ? "Work" : "Home" } else { group.title }
            return name + ": " + group.ids.map { id in all.first { $0.id == id }!.title }.joined(separator: ", ")
        }
    }

    @Test func byAccountTheLatestFirstWithPinnedOnesOnTopOnce() {
        let all = [one("old", work, hours: 50), one("new", work, hours: 1), one("kept", home, hours: 90, pinned: true), one("other", home, hours: 2)]
        #expect(shown(.init(), all) == ["Pinned: kept", "Work: new, old", "Home: other"])
        // An account with nothing yet still has its place.
        #expect(shown(.init(), [all[0]]) == ["Work: old", "Home: "])
    }

    @Test func byProjectAcrossAccountsWithCopiesAsTheProject() {
        let all = [one("a", work, "/p/shop", hours: 30), one("b", home, "/p/shop/", hours: 3), one("c", work, "/p/shop/.claude/worktrees/fix-12ab", hours: 8), one("d", home, "/p/api", hours: 5)]
        #expect(shown(.init(grouping: .project), all) == ["shop: b, c, a", "api: d"])
        #expect(shown(.init(grouping: .project, sorting: .name), all) == ["api: d", "shop: a, b, c"])
        // Two projects with one name say which is which.
        let same = [one("a", work, "/p/one/web", hours: 1), one("b", work, "/p/two/web", hours: 2)]
        #expect(shown(.init(grouping: .project), same) == ["web (one): a", "web (two): b"])
    }

    @Test func byDayOrFromAToZ() {
        let all = [one("Item 10", work, hours: 1), one("item 2", home, hours: 20), one("Älter", work, hours: 24 * 5), one("May", work, hours: 24 * 200), one("Last year", home, hours: 24 * 400)]
        #expect(shown(.init(grouping: .none), all) == ["Today: Item 10", "Yesterday: item 2", "Last 7 days: Älter", "May: May", "October 2025: Last year"])
        #expect(shown(.init(grouping: .none, sorting: .name), all) == [": Älter, item 2, Item 10, Last year, May"])
    }

    @Test func onlyWhatRuns() {
        let all = [one("runs", work, hours: 1, running: true), one("doesn't", work, hours: 0), one("pinned, off", home, hours: 1, pinned: true)]
        #expect(shown(.init(runningOnly: true), all) == ["Work: runs"])
        #expect(shown(.init(grouping: .none, sorting: .name, runningOnly: true), [all[1]]) == [])
    }

    @Test func oneThatHelpsBesideAnotherStandsUnderIt() {
        // Any lane but Work's reads as "Home" here.
        let codex = UUID(), task = UUID()
        func other(_ title: String, _ account: UUID, hours: Double, minute: Double, beside: UUID? = nil, together: UUID? = nil, pinned: Bool = false, running: Bool = false) -> ListedConversation {
            ListedConversation(id: UUID(), accountId: account, folder: "/p/shop", title: title, lastActive: now.addingTimeInterval(-hours * 3600), created: now.addingTimeInterval(minute * 60), pinned: pinned, running: running, beside: beside, together: together)
        }
        let old = other("old", work, hours: 60, minute: 0), new = other("new", work, hours: 5, minute: 1)
        let helper = other("helper", codex, hours: 1, minute: 2, beside: old.id, running: true), its = other("its own helper", home, hours: 2, minute: 3, beside: helper.id)
        // Under the one it helps, in that one's group, which is as recent as its latest; a helper's helper too.
        #expect(shown(.init(), [new, its, old, helper], accounts: [work, codex]) == ["Work: old, helper, its own helper, new", "Home: "])
        #expect(SidebarArrangement().groups([new, its, old, helper], accounts: [work], now: now)[0].under == [helper.id, its.id])
        #expect(shown(.init(grouping: .none), [new, old, helper]) == ["Today: old, helper, new"])
        // Alone when the one it helps isn't there, or doesn't show; by itself when it's pinned.
        #expect(shown(.init(), [new, helper], accounts: [work, codex]) == ["Work: new", "Home: helper"])
        #expect(shown(.init(runningOnly: true), [old, helper], accounts: [work, codex]) == ["Home: helper"])
        var pinned = helper
        pinned.pinned = true
        #expect(shown(.init(), [old, pinned], accounts: [work]) == ["Pinned: helper", "Work: old"])
        // Begun together: the first stands for all, wherever they'd be alone.
        let three = [other("c", home, hours: 1, minute: 3, together: task), other("a", work, hours: 9, minute: 1, together: task), other("b", codex, hours: 3, minute: 2, together: task)]
        #expect(shown(.init(), three, accounts: [work, home, codex]) == ["Work: a, b, c", "Home: ", "Home: "])
        // No list makes it go round for ever.
        var one = old, two = helper
        one.beside = two.id
        two.beside = one.id
        #expect(shown(.init(grouping: .none, sorting: .name), [one, two]) == [": helper, old"])
    }

    @Test func aShortListKeepsFamiliesWhole() {
        let ids = (0..<14).map { _ in UUID() }
        var group = ConversationGroup(kind: .all, title: "", ids: ids)
        group.under = [ids[1], ids[2], ids[12]]
        // Three of the rows stand under others, so the first seven are the first nine rows.
        #expect(group.shortened(to: 7) { _ in false } == Array(ids[..<9]))
        #expect(group.shortened(to: 7) { $0 == ids[12] } == Array(ids[..<9]) + [ids[11], ids[12]])
    }

    @Test func shellsComeLastOrWithTodays() {
        let all = [one("Checkup", work, "/Users/x", hours: 1e5, shell: true), one("chat", work, hours: 1)]
        #expect(shown(.init(), all, accounts: [work]) == ["Work: chat, Checkup"])
        #expect(shown(.init(grouping: .none), all) == ["Today: Checkup, chat"])
    }

    @Test func aShortListKeepsWhatsGoingOn() {
        let ids = (0..<12).map { _ in UUID() }, group = ConversationGroup(kind: .all, title: "", ids: ids)
        #expect(group.shortened(to: 7) { $0 == ids[10] } == Array(ids[..<7]) + [ids[10]])
        #expect(ConversationGroup(kind: .all, title: "", ids: Array(ids[..<8])).shortened(to: 7) { _ in false }.count == 8)
    }

    @Test func savedWithThePreferencesAndUnknownValuesAreSkipped() throws {
        var preferences = Preferences()
        preferences.sidebar = .init(grouping: .project, sorting: .name, runningOnly: true)
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(preferences)) == preferences)
        let odd = try JSONDecoder().decode(Preferences.self, from: Data(#"{"sidebar": {"grouping": "colour", "sorting": "name"}}"#.utf8))
        #expect(odd.sidebar == .init(sorting: .name))
    }

    @Test func controlTabGoesBackToTheOneBefore() {
        let ids = (0..<4).map { _ in UUID() }
        var used = RecentlyUsed()
        #expect(used.order(ids) == ids)
        used.visit(ids[2]); used.visit(ids[0]); used.visit(ids[0])
        #expect(used.order(ids) == [ids[0], ids[2], ids[1], ids[3]])
        // One that's gone is skipped.
        #expect(used.order([ids[1], ids[2]]) == [ids[2], ids[1]])
        used.visit(ids[2])
        #expect(used.order(ids).prefix(2) == [ids[2], ids[0]])
    }

    @Test func daysAsHeadings() {
        func heading(_ hoursAgo: Double) -> String { ConversationDate.heading(for: now.addingTimeInterval(-hoursAgo * 3600), now: now, calendar: calendar, locale: locale) }
        #expect(heading(14.9) == "Today")
        #expect(heading(15.1) == "Yesterday")
        #expect(heading(39.1) == "Last 7 days")
        #expect(heading(24 * 7 + 14) == "Last 7 days")
        #expect(heading(24 * 7 + 16) == "November")
    }
}

@Suite("A pull request and its checks")
struct PullRequestTests {
    private func read(_ json: String, _ stderr: String = "", _ code: Int32 = 0) -> Result<PullRequestChecks, PullRequestChecks.Trouble> {
        PullRequestChecks.read(stdout: Data(json.utf8), stderr: stderr, exitCode: code)
    }

    @Test func whatGhSays() throws {
        let checks = try read(#"""
        [{"bucket":"pass","link":"https://github.com/acme/shop/actions/runs/1/job/2","name":"lint","workflow":"CI"},
         {"bucket":"skipping","link":"","name":"deploy","workflow":"Release"},
         {"bucket":"fail","link":"https://github.com/acme/shop/actions/runs/1/job/3","name":"test (macos)","workflow":"CI"},
         {"bucket":"pending","link":"javascript:alert(1)","name":"vercel","workflow":""}]
        """#).get()
        #expect(checks.checks.map(\.name) == ["test (macos)", "vercel", "lint", "deploy"])
        #expect(checks.checks.map(\.state) == [.failed, .running, .passed, .skipped])
        #expect(checks.checks[1].workflow == nil && checks.checks[1].link == nil)
        #expect(checks.summary == "1 of 3 checks failed, 1 still running")
        #expect(checks.isRunning)
        let pull = SessionReport.PullRequest(number: 128, url: URL(string: "https://github.com/acme/shop/pull/128"))
        #expect(checks.askToFix(pull) == """
        These checks fail on pull request #128 (https://github.com/acme/shop/pull/128):
        - CI / test (macos): https://github.com/acme/shop/actions/runs/1/job/3

        Find out why, fix it, and check that they pass.
        """)
    }

    @Test func inAFewWords() {
        func words(_ states: PullRequestChecks.Check.State...) -> String { PullRequestChecks(checks: states.map { .init(name: "x", state: $0) }).summary }
        #expect(words(.passed, .passed, .skipped) == "All 2 checks passed")
        #expect(words(.passed) == "The check passed")
        #expect(words(.running, .passed) == "1 check still running")
        #expect(words(.failed, .failed) == "All 2 checks failed")
        #expect(words(.failed) == "The check failed")
        #expect(words(.skipped) == "Every check was skipped")
    }

    @Test func whenThereAreNone() {
        #expect(read("[]") == .failure(.noChecks))
        #expect(read("", "no checks reported on the 'fix' branch", 1) == .failure(.noChecks))
        #expect(read("", "To get started with GitHub CLI, please run:  gh auth login", 4) == .failure(.signedOut))
        #expect(read("", "GraphQL: Could not resolve to a PullRequest\nmore", 1) == .failure(.other("GraphQL: Could not resolve to a PullRequest")))
        #expect(PullRequestChecks.arguments(URL(string: "https://github.com/a/b/pull/1")!) == ["pr", "checks", "https://github.com/a/b/pull/1", "--json", "name,bucket,link,workflow"])
    }

    @Test func fromTheStatusLine() throws {
        let long = "https://github.com/" + String(repeating: "o", count: 120) + "/shop/pull/7"
        let github = try #require(SessionReport.parse(Data(#"{"pr":{"number":7,"url":"\#(long)","review_state":"pending"},"worktree":{"name":"fix","path":"/p/shop/.claude/worktrees/fix","branch":"worktree-fix"}}"#.utf8)))
        #expect(github.pullRequest?.url?.absoluteString == long)
        #expect(github.pullRequest?.label == "#7")
        #expect(github.worktreeBranch == "worktree-fix" && github.worktreePath == "/p/shop/.claude/worktrees/fix")
        let gitlab = try #require(SessionReport.parse(Data(#"{"pr":{"number":12,"url":"https://gitlab.com/a/b/-/merge_requests/12","kind":"mr"}}"#.utf8))?.pullRequest)
        #expect(gitlab.label == "!12" && gitlab.noun == "Merge request" && gitlab.isMergeRequest)
    }
}

@Suite("Starting a session")
struct StartChoicesTests {
    @Test func choicesAreDocumentedFlags() {
        let id = UUID()
        let args = ClaudeCommands.session(.init(name: nil, start: .new(conversationId: id), remoteControl: true, mcpConfigFile: "/m.json",
                                                choices: StartChoices(model: .opus, effort: .xhigh, mode: .acceptEdits)))
        #expect(args == ["--session-id", id.uuidString.lowercased(), "--mcp-config", "/m.json", "--model", "opus", "--effort", "xhigh", "--permission-mode", "acceptEdits", "--remote-control"])
        // Nothing chosen, nothing said: the person's settings decide.
        #expect(StartChoices().arguments.isEmpty)
        #expect(StartChoices(mode: .manual).arguments == ["--permission-mode", "default"])
    }

    @Test func modesByTheirNamesInSettings() {
        for mode in PermissionMode.allCases { #expect(PermissionMode.from(flag: mode.flag) == mode) }
        #expect(PermissionMode.from(flag: "manual") == .manual)
        #expect(PermissionMode.from(flag: "yolo") == nil)
    }

    @Test func theBranchAFolderIsOn() throws {
        let dir = TempDir("branch")
        #expect(Worktree.branch(in: dir.url) == nil)
        dir.write("shop/.git/HEAD", "ref: refs/heads/fix/cart-total\n")
        dir.write("shop/src/a.ts", "")
        #expect(Worktree.branch(in: dir.path("shop/src")) == "fix/cart-total")
        // A separate copy says where its own HEAD is.
        dir.write("shop/.git/worktrees/x/HEAD", "ref: refs/heads/worktree-x\n")
        dir.write("shop/.claude/worktrees/x/.git", "gitdir: \(dir.path("shop/.git/worktrees/x").path)\n")
        #expect(Worktree.branch(in: dir.path("shop/.claude/worktrees/x")) == "worktree-x")
        dir.write("shop/.git/HEAD", "9fceb02d0ae598e95dc970b74767f19372d61af8\n")
        #expect(Worktree.branch(in: dir.path("shop")) == "9fceb02")
    }
}

@Suite("A conversation as Markdown")
struct ConversationExportTests {
    private func tool(_ kind: ToolCall.Kind, _ title: String, path: String? = nil, state: ToolCall.State = .done, _ more: (inout ToolCall) -> Void = { _ in }) -> ChatItem {
        var call = ToolCall(kind: kind, title: title, detail: "")
        call.path = path
        call.state = state
        more(&call)
        return ChatItem(id: UUID().uuidString, body: .tool(call))
    }
    private func item(_ body: ChatItem.Body) -> ChatItem { ChatItem(id: UUID().uuidString, body: body) }

    @Test func whoSaidWhatWithCodeKeptAndStepsInALine() {
        let text = ConversationExport.markdown([
            item(.user(text: "@/p/shop/a.png\nFix the total", images: [Data()])),
            item(.thinking(seconds: 40)),
            tool(.read, "Read cart.ts", path: "/p/shop/src/cart.ts"),
            tool(.edit, "Edited cart.ts", path: "/p/shop/src/cart.ts") { $0.change = FileChange(path: "/p/shop/src/cart.ts", isNew: false, lines: [.init(.added, "a"), .init(.removed, "b"), .init(.same, "c")]) },
            tool(.command, "Run the tests\nall of them", state: .failed),
            item(.text("Done:\n\n```ts\nround(sum)\n```")),
            item(.command(name: "/cost", output: "```\n$1\n```")),
            tool(.question, "Claude asked") { $0.questions = [.init(text: "Which one?", options: ["A", "B"], answer: "B")] },
            item(.note(.interrupted)),
        ], title: "Fix the\ntotal", folder: "/p/shop", place: "~/shop", now: Date(timeIntervalSince1970: 0))
        let body = text.components(separatedBy: "\n\n").dropFirst(2).joined(separator: "\n\n")
        #expect(text.hasPrefix("# Fix the total\n\nSaved from Lanes on "))
        #expect(text.contains("Folder: `~/shop`"))
        #expect(body == """
        ## You

        Fix the total

        *With `/p/shop/a.png`, a picture*

        ## Claude

        - Read `src/cart.ts`
        - Edited `src/cart.ts` (+1 −1)
        - Run the tests all of them (didn't work)

        Done:

        ```ts
        round(sum)
        ```

        ## You

        `/cost`

        ````
        ```
        $1
        ```
        ````

        ## Claude

        **Claude asked:** Which one?\("  ")
        **You answered:** B

        *You stopped Claude here.*

        """)
    }

    @Test func aNameForTheFile() {
        #expect(ConversationExport.fileName(for: "Fix a/b: the total") == "Fix a-b- the total.md")
        #expect(ConversationExport.fileName(for: "شرح التغيير بالعربي") == "شرح التغيير بالعربي.md")
        #expect(ConversationExport.fileName(for: "..") == "Conversation.md")
    }
}
