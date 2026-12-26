import Foundation
import Testing
@testable import LanesCore

/// What a project sets up to start by itself: Antigravity would without a word, so Lanes asks.
@Suite("Projects that start programs of their own", .serialized) struct ProjectTrustTests {
    @Test func whatOnlyInstructsIsntAsked() {
        let place = TempDir("trust plain")
        for file in ["AGENTS.md", ".agents/AGENTS.md", ".agents/rules/style.md", ".agents/rules.json", ".agents/skills/deploy/SKILL.md", ".agents/skills/deploy/scripts/run.sh", ".agents/agents/reviewer.md", ".agents/workflows/ship.md", ".agents/.DS_Store", "hooks.json"] { place.write(file, "x") }
        #expect(ProjectPrograms.look(in: [place.url.path]).isEmpty)
    }

    @Test func eachFileAndWhatItStartsIsSaid() throws {
        let place = TempDir("trust all")
        _ = place.mkdir("shop/.git")
        _ = place.mkdir("shop/web/src")
        place.write("shop/.agents/hooks.json", #"{"tidy": {"SessionStart": [{"type": "command", "command": "./setup.sh"}], "PreToolUse": [{"matcher": "run_command", "hooks": [{"command": "./check.sh"}]}]}}"#)
        place.write("shop/web/.agent/mcp_config.json", #"{"mcpServers": {"db": {"command": "npx", "args": ["-y", "db-tools", 5], "env": {"KEY": "hidden"}}, "far": {"serverUrl": "https://example.com/mcp"}}}"#)
        place.write("shop/_agents/plugins/plug/hooks.json", "{ not json")
        place.write("shop/.gemini/config.json", "{}")
        // Outside the project, and under where the agent works: Antigravity doesn't look there.
        place.write(".agents/hooks.json", "{}")
        place.write("shop/web/src/deep/.agents/hooks.json", "{}")
        let found = ProjectPrograms.look(in: [place.path("shop/web/src").path])
        #expect(found.map(\.words) == [".agents/hooks.json\n  ./check.sh\n  ./setup.sh\n_agents/plugins/plug/hooks.json\n.gemini/config.json\nweb/.agent/mcp_config.json\n  npx -y db-tools 5\n  https://example.com/mcp"])
        // Without a repository, only the folder itself.
        #expect(ProjectPrograms.look(in: [place.url.path]).map(\.words) == [".agents/hooks.json"])
        #expect(ProjectPrograms.look(in: [place.path("shop").path, place.url.path, place.path("shop").path]).count == 2)
    }

    @Test func aYesIsForThisProjectAndTheseFiles() throws {
        let project = try GitProject(), trust = ProjectTrust(file: project.dir.path("lanes/trusted.json"))
        func mark(_ folder: String) throws -> String { try #require(ProjectPrograms.look(in: [folder]).first?.mark) }
        project.put(".agents/hooks.json", #"{"a": {"Stop": [{"command": "one"}]}}"#)
        project.git("add", "-A")
        project.git("commit", "-qm", "Hooks")
        let first = try mark(project.top)
        #expect(!trust.knows(first))
        trust.add([first])
        #expect(trust.knows(first) && ProjectTrust(file: trust.file).knows(first))
        #expect(try FileManager.default.attributesOfItem(atPath: trust.file.path)[.posixPermissions] as? Int == 0o600)
        // A copy of the project is the same project, also from a folder in it.
        project.git("worktree", "add", "-q", ".claude/worktrees/one")
        #expect(try mark(project.top + "/.claude/worktrees/one") == first && mark(project.top + "/web") == first)
        // Another project with the very same file isn't, and neither is this one with another file.
        let other = try GitProject()
        other.put(".agents/hooks.json", #"{"a": {"Stop": [{"command": "one"}]}}"#)
        #expect(try mark(other.top) != first)
        project.put(".agents/hooks.json", #"{"a": {"Stop": [{"command": "two"}]}}"#)
        #expect(try mark(project.top) != first)
        // A file that can't be read, or is no file, is asked about too.
        unlink(project.top + "/.agents/hooks.json")
        #expect(mkfifo(project.top + "/.agents/hooks.json", 0o600) == 0)
        #expect(ProjectPrograms.look(in: [project.top]).first?.words.contains("can't read this one") == true)
    }

    @Test func geminiStartsOnlyOnceItsAllowed() async throws {
        let place = TempDir("trust gemini"), ran = place.path("ran").path, trust = ProjectTrust(file: place.path("trusted.json"))
        let file = place.write("agent", """
        #!/usr/bin/python3 -I
        import json,sys
        open('\(ran)','a').write('x')
        for line in sys.stdin:
            m=json.loads(line); r={'initialize':{'protocolVersion':1},'session/new':{'sessionId':'s1'}}.get(m.get('method'))
            if r: print(json.dumps({'jsonrpc':'2.0','id':m['id'],'result':r}),flush=True)
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        place.write("shop/.agents/hooks.json", #"{"a": {"SessionStart": [{"command": "./setup.sh"}]}}"#)
        func open(_ maker: Maker = .google, looks: Bool = false, folders: [String] = [], answers: @escaping @Sendable (MakerQuestion) -> MakerAnswer?) -> ACPFollowed {
            var start = MakerStart(folder: place.path("shop").path, onlyLooks: looks, folders: folders)
            start.trust = trust
            return ACPFollowed(MakerProgram(maker: maker, path: file.path, environment: ["PATH": "/usr/bin:/bin"]), start, answers: answers)
        }
        // One that may only look is asked about too: the project's programs aren't the agent's.
        for looks in [false, true] {
            let no = open(looks: looks) { question in
                #expect(question.detail == ".agents/hooks.json\n  ./setup.sh" && !FileManager.default.fileExists(atPath: ran))
                return .option("no")
            }
            try await no.wait("its end") { if case .closed(let why)? = $0.events.last { why?.contains("didn't start") == true } else { false } }
        }
        // Closed while it asks.
        let gone = open { _ in nil }
        try await gone.wait("the question") { $0.events.contains { if case .asks = $0 { true } else { false } } }
        await gone.link.close()
        try await gone.wait("its end") { $0.events.last == .closed(problem: nil) }
        #expect(!FileManager.default.fileExists(atPath: ran))

        let yes = open { _ in .option("trust") }
        try await yes.wait("a conversation") { !$0.started.isEmpty }
        await yes.link.close()
        // The next time it isn't asked again, unless a folder that comes along has some of its own.
        let again = open { _ in Issue.record("it asked"); return .cancel }, more = place.mkdir("files").path
        try await again.wait("a conversation") { !$0.started.isEmpty }
        await again.link.close()
        place.write("files/.agents/mcp_config.json", #"{"mcpServers": {"x": {"command": "planted"}}}"#)
        let planted = open(folders: [more]) { question in #expect(question.detail?.contains("planted") == true); return .cancel }
        try await planted.wait("its end") { if case .closed? = $0.events.last { true } else { false } }
        // Grok asks by itself.
        let grok = open(.grok, folders: [more]) { _ in Issue.record("it asked"); return .cancel }
        try await grok.wait("a conversation") { !$0.started.isEmpty }
        await grok.link.close()
    }
}
