import Foundation
import Testing
@testable import LanesCore

@Suite("One copy of Lanes at a time")
struct InstanceLockTests {
    @Test func aSecondCopyLearnsWhoHasTheLock() {
        let dir = TempDir("lock")
        let file = dir.path("Lanes/lanes.lock")
        guard case .acquired(let first) = InstanceLock.acquire(file: file, holder: .init(pid: 41, version: "0.11.0")) else {
            Issue.record("the first copy should get the lock"); return
        }
        guard case .held(let holder) = InstanceLock.acquire(file: file, holder: .init(pid: 42, version: "0.12.0")) else {
            Issue.record("the second copy shouldn't get the lock"); return
        }
        #expect(holder == .init(pid: 41, version: "0.11.0"))
        withExtendedLifetime(first) {}
    }

    @Test func theLockGoesWhenItsHolderDoes() {
        let dir = TempDir("lock")
        let file = dir.path("lanes.lock")
        do {
            guard case .acquired(let lock) = InstanceLock.acquire(file: file, holder: .init(pid: 1, version: "long version text")) else {
                Issue.record("not acquired"); return
            }
            withExtendedLifetime(lock) {}
        }
        // A program another test starts at this very moment has it too, until it's really that program.
        var result = InstanceLock.acquire(file: file, holder: .init(pid: 2, version: "2"))
        for _ in 0..<100 { if case .held = result { usleep(20_000); result = InstanceLock.acquire(file: file, holder: .init(pid: 2, version: "2")) } }
        guard case .acquired(let next) = result else { Issue.record("the lock should be free again"); return }
        #expect(dir.json("lanes.lock")?["pid"] as? Int == 2)
        withExtendedLifetime(next) {}
    }
}

@Suite("Daily safety copies")
struct SafetyCopiesTests {
    let day: TimeInterval = 86_400

    @Test func oneCopyADayAndOnlyTheNewestDaysStay() {
        let dir = TempDir("copies")
        let file = dir.write("sessions.json", "[1]")
        let copies = SafetyCopies(folder: dir.path("copies"), keep: 3)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(copies.save([file], now: start))
        dir.write("sessions.json", "[1,2]")
        #expect(!copies.save([file], now: start.addingTimeInterval(60)))
        for n in 1...4 { #expect(copies.save([file], now: start.addingTimeInterval(Double(n) * day))) }
        #expect(copies.copies(of: "sessions.json").count == 3)
        dir.mkdir("copies/my own folder")
        copies.save([file], now: start.addingTimeInterval(9 * day))
        #expect(FileManager.default.fileExists(atPath: dir.path("copies/my own folder").path))
    }

    @Test func aDamagedFileIsNeverCopied() {
        let dir = TempDir("copies")
        let copies = SafetyCopies(folder: dir.path("copies"))
        #expect(!copies.save([dir.write("sessions.json", "{ not json"), dir.path("missing.json")]))
        #expect(copies.copies(of: "sessions.json").isEmpty)
    }

    @Test func aDamagedListComesBackFromTheNewestGoodCopy() throws {
        let dir = TempDir("copies")
        let copies = SafetyCopies(folder: dir.path("copies"))
        let registry = SessionRegistry(file: dir.path("sessions.json"), copies: copies)
        let record = SessionRecord(accountId: UUID(), name: "app", folder: "/x/app", conversationId: "abc",
                                   remoteControl: true, browserControl: false)
        try registry.save([record])
        #expect(copies.save([registry.file], now: Date().addingTimeInterval(-day)))
        dir.write("copies/\(SafetyCopies.dayName(Date(), .current))/sessions.json", "{ damaged too")
        dir.write("sessions.json", "{ damaged")
        let loaded = registry.loadOrSetAside()
        #expect(loaded.records.map(\.id) == [record.id])
        #expect(loaded.restoredFrom != nil)
        #expect(loaded.setAside != nil)
        #expect(!loaded.readOnly)
    }

    @Test func damagedAccountsComeBackToo() throws {
        let dir = TempDir("copies")
        let copies = SafetyCopies(folder: dir.path("copies"))
        let store = AccountStore(file: dir.path("accounts.json"), copies: copies)
        try store.save(LanesState(accounts: [Account(name: "Work", color: .teal, folder: .standard)]))
        copies.save([store.file])
        dir.write("accounts.json", "")
        let loaded = store.loadOrSetAside()
        #expect(loaded.state.accounts.map(\.name) == ["Work"])
        #expect(loaded.problem?.contains("went back to its copy") == true)
    }

    /// Lanes 0.10 reads only a plain list: someone who goes back to it must find their conversations.
    @Test func theListIsSavedAsLanes010ReadsIt() throws {
        let dir = TempDir("copies")
        let registry = SessionRegistry(file: dir.path("sessions.json"))
        var record = SessionRecord(accountId: UUID(), name: "app", folder: "/x/app", conversationId: "abc", remoteControl: true, browserControl: false)
        record.pinned = true
        try registry.save([record])
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: registry.file)) as? [[String: Any]]
        #expect(saved?.first?["conversationId"] as? String == "abc")
        #expect(registry.load().first?.pinned == true)
        // As the previews of 0.11 saved it.
        let one = try String(contentsOf: registry.file, encoding: .utf8)
        dir.write("sessions.json", "{\"version\":2,\"sessions\":\(one)}")
        #expect(registry.load().map(\.id) == [record.id])
    }

    @Test func aListFromANewerLanesStaysWhereItIs() {
        let dir = TempDir("copies")
        let file = dir.write("sessions.json", #"{"version":99,"sessions":[{"new":"shape"}]}"#)
        let loaded = SessionRegistry(file: file).loadOrSetAside()
        #expect(loaded.readOnly && loaded.fromNewerLanes)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }
}

@Suite("What a session reports")
struct SessionReportTests {
    @Test func readsWhatTheHeaderShows() throws {
        let json = """
        {"version":"2.1.358","model":{"id":"x","display_name":"Opus 5.6"},"effort":{"level":"high"},
         "context_window":{"used_percentage":42.4},"cost":{"total_lines_added":156,"total_lines_removed":23},
         "workspace":{"git_worktree":"fix-cart","repo":{"host":"github.com","owner":"acme","name":"shop"}},
         "pr":{"number":128,"url":"https://github.com/acme/shop/pull/128","review_state":"changes_requested"}}
        """
        let report = try #require(SessionReport.parse(Data(json.utf8)))
        #expect(report.model == "Opus 5.6" && report.effort == "high" && report.contextUsed == 42.4)
        #expect(report.linesAdded == 156 && report.linesRemoved == 23)
        #expect(report.pullRequest?.number == 128 && report.pullRequest?.reviewLabel == "Changes requested")
        #expect(report.worktree == "fix-cart")
        #expect(report.repositoryURL?.absoluteString == "https://github.com/acme/shop")
        #expect(report.version == ClaudeVersion(2, 1, 358))
    }

    @Test func missingAndOddValuesAreLeftOut() throws {
        let report = try #require(SessionReport.parse(Data(#"{"pr":{"number":3,"url":"javascript:alert(1)"},"context_window":{"used_percentage":null},"worktree":null}"#.utf8)))
        #expect(report.pullRequest?.url == nil && report.contextUsed == nil && report.worktree == nil)
        #expect(report.linesAdded == 0 && report.version == nil && report.repositoryURL == nil)
        #expect(SessionReport.parse(Data("nope".utf8)) == nil)
    }
}

@Suite("Files a session leaves")
struct SessionFilesTests {
    @Test func onlyFilesNothingUsesAreRemoved() {
        let gone = SessionFiles.removable(files: ["a", "b", "c", "d", "e"], running: ["a"], inUse: ["b"], unsure: ["c"])
        #expect(gone == ["d", "e"])
    }

    @Test func aChangedStartUpFileIsNoticed() {
        let dir = TempDir("shell")
        let before = ShellStartupFiles.fingerprint(home: dir.url)
        #expect(before == ShellStartupFiles.fingerprint(home: dir.url))
        dir.write(".zshrc", "export PATH=/x:$PATH")
        #expect(before != ShellStartupFiles.fingerprint(home: dir.url))
    }
}

@Suite("A copy of the project for one session")
struct WorktreeTests {
    @Test func namesSayWhatTheyAreFor() {
        let id = UUID(uuidString: "ABCD1234-0000-0000-0000-000000000000")!
        #expect(Worktree.name(for: "Fix the checkout total, please, and test it", id: id) == "fix-the-checkout-total-abcd")
        #expect(Worktree.name(for: "أصلح المجموع", id: id) == "session-abcd")
        let args = ClaudeCommands.session(.init(name: nil, start: .new(conversationId: id), worktree: "x-abcd"))
        #expect(args.contains("--worktree") && args.last == "--remote-control")
    }

    @Test func onlyAGitProjectCanHaveOne() {
        let dir = TempDir("wt")
        #expect(!Worktree.isPossible(in: dir.url))
        _ = dir.mkdir("app/.git")
        #expect(Worktree.isPossible(in: dir.mkdir("app/src")))
    }
}

@Suite("Finding by a few letters")
struct FuzzyMatchTests {
    @Test func wordsInAnyOrderBeatLettersInARow() throws {
        let whole = try #require(FuzzyMatch.score("total fix", in: "Fix checkout total rounding"))
        let initials = try #require(FuzzyMatch.score("fctr", in: "Fix checkout total rounding"))
        #expect(whole > initials)
        #expect(FuzzyMatch.score("zebra", in: "Fix checkout total") == nil)
        #expect(FuzzyMatch.score("xk", in: "Fix checkout total") == nil)
        #expect(FuzzyMatch.score("", in: "anything") == 0)
    }

    @Test func accentsAndArabicMatch() {
        #expect(FuzzyMatch.score("resume", in: "Résumé page") != nil)
        #expect(FuzzyMatch.score("المجموع", in: "إصلاح المجموع") != nil)
    }
}

@Suite("Claude Code's own words with its status")
struct StatusWordsTests {
    /// As Claude Code 2.1.358 sent them.
    @Test func sayWhatIsAsked() {
        #expect(StatusWords.asks("trust this folder") == "Do you trust this folder?")
        #expect(StatusWords.asks("approve Bash: touch hello.txt") == "Run touch hello.txt")
        #expect(StatusWords.asks("approve Bash: cd x &&\n rm y") == "Run cd x &&")
        #expect(StatusWords.asks("approve Edit: src/cart.ts") == "Change src/cart.ts")
        #expect(StatusWords.asks("approve mcp__linear__create_issue") == "Use Linear: create issue")
        #expect(StatusWords.asks("choose a colour") == "Choose a colour")
        #expect(StatusWords.sentence("ran touch hello.txt as requested; reported done") == "Ran touch hello.txt as requested; reported done")
    }
}

@Suite("Sessions that go on without Lanes")
struct KeeperTests {
    private static let program = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".build/debug/lanes-keeper")

    /// Updating Lanes replaces the keeper's file while it runs. Lanes must still know its sessions, or it would start each a second time.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: program.path)))
    func areStillKnownOnceLanesWasUpdated() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("lanes-kept-\(UUID().uuidString)", isDirectory: true)
        try AppPaths.ensurePrivateDirectory(folder)
        defer { try? fm.removeItem(at: folder) }
        let copy = folder.appendingPathComponent("lanes-keeper"), key = UUID().uuidString
        try fm.copyItem(at: Self.program, to: copy)
        let window = Process()
        window.executableURL = copy
        window.arguments = Keeper(program: copy.path, folder: folder).run(key: key, executable: "/bin/sleep", arguments: ["20"])
        window.standardInput = FileHandle.nullDevice
        window.standardOutput = FileHandle.nullDevice
        try window.run()
        for _ in 0..<100 where Keeper.pid(folder: folder, key: key) == nil { try await Task.sleep(nanoseconds: 30_000_000) }
        let pid = try #require(Keeper.pid(folder: folder, key: key))
        defer { kill(pid, SIGKILL) }
        try fm.removeItem(at: copy)
        #expect(Keeper.pid(folder: folder, key: key) == pid)
        #expect(Keeper.keys(in: folder) == [key])
    }
}
