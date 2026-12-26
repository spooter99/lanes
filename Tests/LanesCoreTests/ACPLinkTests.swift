import Foundation
import Testing
@testable import LanesCore

/// The engine with small programs that misbehave in one way each.
@Suite("Agents over ACP: programs that are slow, silent, chatty or gone", .serialized) struct ACPLinkTests {
    /// Greets, opens "s1", and then does what `more` says with each message `m`.
    private static func script(_ more: String) -> String {
        """
        #!/usr/bin/python3 -I
        import json,signal,sys,time,threading,os
        def say(**m): sys.stdout.write(json.dumps({'jsonrpc':'2.0',**m})+'\\n'); sys.stdout.flush()
        def update(**u): say(method='session/update',params={'sessionId':'s1','update':u})
        models={'currentModelId':'a','availableModels':[{'modelId':'a','name':'A'},{'modelId':'b','name':'B'}]}
        for line in sys.stdin:
            m=json.loads(line); method=m.get('method')
            if method=='initialize': say(id=m['id'],result={'protocolVersion':1,'_meta':{'modelState':models}}); continue
            if method=='session/new': say(id=m['id'],result={'sessionId':'s1','models':models}); continue
        \(more.split(separator: "\n", omittingEmptySubsequences: false).map { "    " + $0 }.joined(separator: "\n"))
        """
    }

    private func open(_ maker: Maker, _ place: TempDir, _ more: String, _ change: (inout MakerStart) -> Void = { _ in }) throws -> ACPFollowed {
        var start = MakerStart(folder: place.url.path)
        change(&start)
        return ACPFollowed(try program(maker, place, more), start)
    }

    private func program(_ maker: Maker, _ place: TempDir, _ more: String) throws -> MakerProgram {
        let file = place.write("agent", Self.script(more))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return MakerProgram(maker: maker, path: file.path, environment: ["PATH": "/usr/bin:/bin"])
    }

    @Test func aMessageRightAfterAChangeGoes() async throws {
        let place = TempDir("acp change")
        let one = try open(.grok, place, """
        if method=='session/set_model': time.sleep(.4); models['currentModelId']='b'; say(id=m['id'],result={'models':models})
        if method=='session/prompt': update(sessionUpdate='agent_message_chunk',content={'type':'text','text':'With '+models['currentModelId']}); say(id=m['id'],result={'stopReason':'end_turn'})
        """)
        try await one.wait("a conversation") { !$0.started.isEmpty }
        await one.link.set(model: "b", effort: nil)
        try await one.turn("Hello")
        #expect(one.chat.texts == ["With b"] && one.chat.ends == [.done])
        await one.link.close()
    }

    /// It's told to stop and goes on as if it hadn't heard, without a pause.
    @Test func oneThatNeverStopsTalkingIsStopped() async throws {
        let place = TempDir("acp chatty")
        let one = try open(.google, place, """
        if method=='session/prompt':
            def talk():
                while True: update(sessionUpdate='agent_thought_chunk',content={'type':'text','text':'and '})
            threading.Thread(target=talk,daemon=True).start()
        """)
        try await one.wait("a conversation") { !$0.started.isEmpty }
        #expect(await one.link.send(MakerMessage("Go")))
        try await one.wait("its thoughts") { $0.events.contains(.doing("Thinking")) }
        await one.link.interrupt()
        try await one.wait("the stop", 14) { $0.ends == [.interrupted] }
        await one.link.close()
        try await one.wait("the end") { $0.events.last == .closed(problem: nil) }
    }

    @Test func closingEndsOneThatWontGo() async throws {
        let place = TempDir("acp stubborn")
        let one = try open(.grok, place, """
        if method=='session/prompt':
            signal.signal(signal.SIGTERM,signal.SIG_IGN); update(sessionUpdate='tool_call',toolCallId='c',title='x',kind='execute',status='in_progress',rawInput={'command':'x'})
            while True: time.sleep(1)
        """)
        try await one.wait("a conversation") { !$0.started.isEmpty }
        let pid = try #require(one.link.pid)
        #expect(await one.link.send(MakerMessage("Go")))
        try await one.wait("the step") { !$0.calls.isEmpty }
        await one.link.close()
        try await one.wait("the end") { $0.events.last == .closed(problem: nil) }
        #expect(one.chat.calls.first?.state == .failed && kill(pid, 0) != 0)
        #expect(await one.link.send(MakerMessage("Anyone?")) == false)
    }

    @Test func aCheckThatIsNeverAnsweredEnds() async throws {
        let place = TempDir("acp check"), file = place.write("agent", "#!/bin/sh\ntrap '' TERM\nwhile true; do sleep 1; done\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        let program = MakerProgram(maker: .grok, path: file.path, environment: ["PATH": "/usr/bin:/bin"]), began = Date()
        #expect(await ACPEngine().check(program, patience: 0.5).problem == "Grok Build didn't answer.")
        #expect(Date().timeIntervalSince(began) < 12)
    }

    @Test func oneClosedBeforeItStartsNeverDoes() async throws {
        let place = TempDir("acp closed"), one = try open(.grok, place, "pass")
        await one.link.close()
        try await one.wait("the end") { $0.events == [.closed(problem: nil)] }
        #expect(one.link.pid.map { kill($0, 0) != 0 } ?? true)
    }

    /// The window opens a conversation: looking through a large folder first isn't its to wait for.
    @Test func openingTakesNoTime() async throws {
        let place = TempDir("acp large")
        for index in 0..<3_000 { place.write("shop/a\(index).ts", "") }
        let program = try program(.google, place, "pass")
        var took: [TimeInterval] = []
        // The quickest of a few: the Mac can be busy with something else.
        for _ in 0..<4 {
            let began = Date(), link = ACPEngine().open(program, MakerStart(folder: place.path("shop").path, onlyLooks: true))
            took.append(Date().timeIntervalSince(began))
            for await event in link.events { if case .started = event { break } }
            await link.close()
        }
        #expect(try #require(took.min()) < 0.02)
    }
}
