import Foundation
import Testing
@testable import LanesCore
@testable import LanesTools

/// Opt-in, as the engines' own tests with the real programs (`LANES_TEST_CODEX`, `LANES_TEST_GROK`, `LANES_TEST_AGY`):
/// each starts the real `lanes-tools`, asks a pretend Lanes, and asks the person only about what isn't allowed.
@Suite("A project's tools in the real programs", .serialized) struct LeadToolsRealTests {
    /// Lanes' end of it, which keeps what it was asked.
    private final class PretendLanes: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String] = []
        private var listener: ToolListener?
        let tools: MakerTools
        var calls: [String] { lock.withLock { kept } }

        init(in dir: URL) {
            let socket = dir.appendingPathComponent("tools.sock").path
            tools = MakerTools(name: ToolList.server, command: HelperRun.program, environment: [ToolProgram.socketVariable: socket, ToolProgram.secretVariable: "s3"], allowed: ToolList.reading)
            listener = ToolListener(path: socket) { [weak self] request in
                self?.lock.withLock { self?.kept.append("\(request.secret) \(request.tool)") }
                return ToolReply("[3f2a9c1e] Checkout totals\n  Codex, done")
            }
        }

        deinit { listener?.close() }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LANES_TEST_CODEX"] != nil), .timeLimit(.minutes(2))) func codexUsesThem() async throws {
        let bench = try CodexRealTests.Bench(), lanes = PretendLanes(in: bench.place.url)
        for mode in ["ask", "edits"] {
            let ear = CodexEar(CodexEngine().open(bench.program, MakerStart(folder: bench.place.path("project").path, mode: mode, instructions: "You lead.", tools: [lanes.tools])), in: bench.place)
            _ = try await ear.started()
            #expect(await ear.link.send(MakerMessage("Use lanes list_chats")))
            #expect(try await ear.ended() == .done)
            #expect(await ear.said.questions.isEmpty)
            let looked = await ear.said.calls.last
            #expect(looked?.words == "Looked over the chats" && looked?.server == "lanes" && looked?.output.contains("Checkout totals") == true)
            #expect(await ear.link.send(MakerMessage("Use lanes stop_chat")))
            let question = try await ear.asked()
            #expect(question.title == "Stop a chat?" && lanes.calls.last == "s3 list_chats")
            await ear.link.answer(question.id, .option("accept"))
            #expect(try await ear.ended() == .done && lanes.calls.last == "s3 stop_chat")
            await ear.link.close()
        }
    }

    private func overACP(_ maker: Maker, _ path: String, _ call: (String) -> [String: Any]) async throws {
        let stage = try ACPRealTests.Stage(), lanes = PretendLanes(in: stage.root)
        try stage.plays(["Look over": [call("list_chats"), ["say": "One is done."]], "Stop it": [call("stop_chat"), ["say": "Stopped."]]])
        let one = ACPFollowed(stage.program(maker, path), MakerStart(folder: stage.project, instructions: "You lead MANGO.", tools: [lanes.tools]))
        one.answers = { question in question.options.first { [.allowOnce].contains($0.kind) }.map { .option($0.id) } ?? .option("trust") }
        try await one.turn("Look over the chats")
        #expect(try await stage.heard().contains("MANGO"))
        #expect(lanes.calls == ["s3 list_chats"] && !one.chat.events.contains { if case .asks(let question) = $0 { return question.title != "Trust this folder?" } else { return false } })
        let looked = one.chat.calls.last
        #expect(looked?.words == "Looked over the chats" && looked?.output.contains("Checkout totals") == true, "\(String(describing: looked))")
        try await one.turn("Stop it")
        #expect(lanes.calls == ["s3 list_chats", "s3 stop_chat"] && one.chat.events.contains { if case .asks(let question) = $0 { return question.title == "Stop a chat?" } else { return false } })
        await one.link.close()
    }

    @Test(.enabled(if: ACPRealTests.grok != nil), .timeLimit(.minutes(2))) func grokUsesThem() async throws {
        try await overACP(.grok, ACPRealTests.grok!) { ["call": "use_tool", "args": ["tool_name": "lanes__\($0)", "tool_input": ["chat": "3f2a9c1e"]] as [String: Any]] }
    }

    @Test(.enabled(if: ACPRealTests.agy != nil), .timeLimit(.minutes(2))) func antigravityUsesThem() async throws {
        try await overACP(.google, ACPRealTests.agy!) { ["call": "call_mcp_tool", "args": ["ServerName": "lanes", "ToolName": $0, "Arguments": ["chat": "3f2a9c1e"]] as [String: Any]] }
    }
}
