import Foundation
import Testing
@testable import LanesCore

@Suite("Guards before changing an account")
struct SessionGuardTests {
    func agent(pid: Int32? = nil, kind: AgentSession.Kind = .interactive, backgroundId: String? = nil,
               state: String? = nil) -> AgentSession {
        AgentSession(pid: pid, cwd: "/tmp", kind: kind, startedAt: nil, sessionId: nil, name: nil, status: nil,
                     waitingFor: nil, backgroundId: backgroundId, state: state)
    }

    @Test func onlySessionsLanesDidNotStartCount() {
        let list = [agent(pid: 100), agent(pid: 200),
                    agent(kind: .background, backgroundId: "bg-ours", state: "running"),
                    agent(kind: .background, backgroundId: "bg-theirs", state: "running"),
                    agent(kind: .background, backgroundId: "bg-done", state: "done"),
                    // A kind Lanes doesn't know counts, so the guards fail safe.
                    agent(pid: 300, kind: .other)]
        let external = SessionGuard.external(list, ownPids: [100], ownBackgroundIds: ["bg-ours"])
        #expect(external.map(\.pid) == [200, nil, 300])
        #expect(external.compactMap(\.backgroundId) == ["bg-theirs"])
    }

    @Test func aConversationOpenElsewhereIsFound() {
        func open(_ pid: Int32?, _ conversation: String, kind: AgentSession.Kind = .interactive,
                  state: String? = nil) -> AgentSession {
            AgentSession(pid: pid, cwd: "/tmp", kind: kind, sessionId: conversation, state: state)
        }
        // The Claude app has the conversation open; an earlier background run of it is done.
        let list = [open(501, "conv-a"), open(502, "conv-a", kind: .background, state: "done"),
                    open(503, "conv-b")]
        #expect(SessionGuard.holding(conversation: "conv-a", in: list).map(\.pid) == [501])
        #expect(SessionGuard.holding(conversation: "conv-c", in: list).isEmpty)
        // No id yet (a list of earlier conversations, nothing picked): nothing to match.
        #expect(SessionGuard.holding(conversation: "", in: [open(1, "")]).isEmpty)
        // Lanes' own process doesn't count as somewhere else.
        let external = SessionGuard.external(list, ownPids: [501], ownBackgroundIds: [])
        #expect(SessionGuard.holding(conversation: "conv-a", in: external).isEmpty)
    }

    @Test func actingNeedsARecentAnswer() {
        let now = Date()
        #expect(SessionGuard.blocker(checkedAt: nil, external: [], now: now) == .notChecked)
        #expect(SessionGuard.blocker(checkedAt: now.addingTimeInterval(-31), external: [], now: now) == .notChecked)
        #expect(SessionGuard.blocker(checkedAt: now.addingTimeInterval(-5), external: [agent(pid: 1)], now: now) == .outsideSession)
        #expect(SessionGuard.blocker(checkedAt: now.addingTimeInterval(-5), external: [], now: now) == nil)
    }
}

@Suite("Saved files Lanes can't use")
struct SavedFileTests {
    @Test func unreadableSessionsAreSetAside() throws {
        let dir = TempDir("store")
        let file = dir.write("sessions.json", "{ not json")
        let loaded = SessionRegistry(file: file).loadOrSetAside()
        #expect(loaded.records.isEmpty)
        #expect(!loaded.readOnly)
        let kept = try #require(loaded.setAside)
        #expect(try String(contentsOf: kept, encoding: .utf8) == "{ not json")
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aFileThatCantBeMovedAsideIsNeverSavedOver() throws {
        let dir = TempDir("store")
        let folder = dir.mkdir("locked")
        let file = dir.write("locked/sessions.json", "{ not json")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            withExtendedLifetime(dir) {}
        }
        let loaded = SessionRegistry(file: file).loadOrSetAside()
        #expect(loaded.readOnly)
        #expect(loaded.setAside == nil)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func accountsFromANewerLanesStayWhereTheyAre() {
        let dir = TempDir("store")
        let file = dir.write("accounts.json", #"{"version":99,"accounts":[],"preferences":{}}"#)
        let loaded = AccountStore(file: file).loadOrSetAside()
        #expect(loaded.readOnly)
        #expect(loaded.problem?.contains("newer version") == true)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func unreadableAccountsAreSetAside() {
        let dir = TempDir("store")
        let file = dir.write("accounts.json", "{ not json")
        let loaded = AccountStore(file: file).loadOrSetAside()
        #expect(!loaded.readOnly)
        #expect(loaded.problem?.contains("kept as accounts.json.unreadable-") == true)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

@Suite("Saved conversations and terminals")
struct SessionRecordTests {
    /// sessions.json as Lanes 0.10 wrote it, before terminals: no `kind`.
    static let beforeTerminals = #"""
    [{"accountId":"6F9619FF-8B86-D011-B42D-00C04FC964FF","autoTitle":"Fix the login bug","browserControl":false,
      "conversationId":"abc","createdAt":"2026-11-20T10:00:00Z","folder":"/x/app",
      "id":"0E984725-C51C-4BF4-9960-E1C80E27ABA0","lastStartedAt":"2026-11-21T10:00:00Z","name":"app",
      "remoteControl":true,"running":true}]
    """#

    @Test func recordsFromBeforeTerminalsAreConversations() throws {
        let dir = TempDir("store")
        let loaded = SessionRegistry(file: dir.write("sessions.json", Self.beforeTerminals)).loadOrSetAside()
        #expect(loaded.setAside == nil)
        let record = try #require(loaded.records.first)
        #expect(record.kind == .claude)
        #expect(record.conversationId == "abc")
        #expect(record.autoTitle == "Fix the login bug")
        #expect(record.customTitle == nil)
        #expect(record.running)
    }

    @Test func terminalsAreSavedAndReadBack() throws {
        let dir = TempDir("store")
        let registry = SessionRegistry(file: dir.path("sessions.json"))
        var terminal = SessionRecord(kind: .terminal, accountId: UUID(), name: "app 2", folder: "/x/app",
                                     conversationId: "", remoteControl: false, browserControl: false)
        terminal.customTitle = "Dev server"
        let conversation = SessionRecord(accountId: UUID(), name: "app", folder: "/x/app", conversationId: "abc",
                                         remoteControl: true, browserControl: false)
        try registry.save([terminal, conversation])
        let loaded = registry.loadOrSetAside().records
        #expect(loaded.map(\.kind) == [.terminal, .claude])
        #expect(loaded.map(\.id) == [terminal.id, conversation.id])
        #expect(loaded.first?.customTitle == "Dev server")
        #expect(loaded.first?.displayTitle == "Dev server")
        #expect(loaded.first?.hasConversation == false)
        #expect(dir.read("sessions.json")?.contains(#""kind" : "terminal""#) == true)
    }

    @Test func aKindFromANewerLanesKeepsTheFileReadable() throws {
        let dir = TempDir("store")
        let newer = Self.beforeTerminals.replacingOccurrences(of: #""name":"app""#, with: #""name":"app","kind":"notebook""#)
        let loaded = SessionRegistry(file: dir.write("sessions.json", newer)).loadOrSetAside()
        #expect(loaded.setAside == nil)
        #expect(loaded.records.count == 1)
        #expect(loaded.records.first?.kind == .claude)
    }
}

@Suite("Running short commands")
struct ProcessRunnerTests {
    @Test func aChildThatKeepsThePipeOpenDoesNotHang() async throws {
        let start = Date()
        let output = try await ProcessRunner.run("/bin/sh", ["-c", "/bin/sleep 5 & echo hi"], environment: [:], timeout: 20).get()
        #expect(output.exitCode == 0)
        #expect(output.stdoutText.contains("hi"))
        #expect(Date().timeIntervalSince(start) < 4)
    }

    @Test func aCommandThatRunsTooLongIsStopped() async throws {
        let start = Date()
        let output = try await ProcessRunner.run("/bin/sleep", ["10"], environment: [:], timeout: 0.5).get()
        #expect(output.timedOut)
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func inputStaysOpenUntilTheAnswerArrives() async throws {
        // Like a server: it answers what it reads and quits only when its input closes.
        let start = Date()
        let output = try await ProcessRunner.run("/bin/cat", [], environment: [:], timeout: 10,
                                                 input: Data("one\ntwo\n".utf8),
                                                 doneWhen: { String(decoding: $0, as: UTF8.self).contains("two\n") }).get()
        #expect(!output.timedOut)
        #expect(output.stdoutText == "one\ntwo\n")
        #expect(Date().timeIntervalSince(start) < 4)
    }

    @Test func inputWithoutAnEndIsClosedAtOnce() async throws {
        let output = try await ProcessRunner.run("/bin/cat", [], environment: [:], timeout: 10,
                                                 input: Data("hello".utf8)).get()
        #expect(!output.timedOut)
        #expect(output.stdoutText == "hello")
    }

    @Test func aServerThatKeepsRunningAfterItsAnswerIsStopped() async throws {
        let start = Date()
        let output = try await ProcessRunner.run("/bin/sh", ["-c", "/bin/cat; exec /bin/sleep 30"], environment: [:],
                                                 timeout: 20, input: Data("done\n".utf8),
                                                 doneWhen: { !$0.isEmpty }).get()
        #expect(!output.timedOut)
        #expect(output.stdoutText == "done\n")
        #expect(Date().timeIntervalSince(start) < 6)
    }

    /// A Mac that's busy, as it is with several agents at work, can take seconds to get round to reading what a command said.
    @Test func allOfItIsThereOnABusyMac() async throws {
        let output = try await ProcessRunner.run("/bin/sh", ["-c", "head -c 30000 /dev/zero; sleep 0.2; head -c 30000 /dev/zero"], environment: ["PATH": "/usr/bin:/bin"], timeout: 20,
                                                 doneWhen: { _ in Thread.sleep(forTimeInterval: 1.6); return false }).get()
        #expect(output.stdout.count == 60_000)
    }

    /// What something it left behind goes on saying isn't its own: what it said itself is there.
    @Test func whatItSaidItselfIsThereWhenItLeavesSomethingBehind() async throws {
        let output = try await ProcessRunner.run("/bin/sh", ["-c", "/bin/sleep 6 & head -c 50000 /dev/zero"], environment: ["PATH": "/usr/bin:/bin"], timeout: 20).get()
        #expect(output.stdout.count == 50_000)
    }

    @Test func aProgramThatCantStartFails() async {
        let result = await ProcessRunner.run("/nonexistent/lanes-test-program", [], environment: [:], timeout: 5)
        if case .success = result { Issue.record("a missing program must fail to start") }
    }
}
