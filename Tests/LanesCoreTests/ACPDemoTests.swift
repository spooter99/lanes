import Foundation
import Testing
@testable import LanesCore

/// The whole way: the engine, a program with its pipes, and the demo's stand-ins (scripts/demo/grok, and agy,
/// a link to it), which speak the protocol as each maker's own does.
@Suite("Agents over ACP: with the demo's stand-ins", .serialized) struct ACPDemoTests {
    private final class Stage: @unchecked Sendable {
        let place = TempDir("acp demo")
        let maker: Maker
        var signedOut = false

        init(_ maker: Maker) {
            self.maker = maker
            place.write("shop/src/cart.ts", "import { round } from './money'\n\nexport function total(lines: Line[]) {\n  const sum = lines.reduce((a, l) => a + l.price * l.qty, 0)\n  return round(sum)\n}\n")
        }

        var program: MakerProgram {
            let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/demo/\(maker.command)").path
            let name = maker == .grok ? "GROK" : "AGY"
            return MakerProgram(maker: maker, path: file, environment: ["HOME": place.url.path, "PATH": "/usr/bin:/bin", "DEMO_\(name)_PACE": "0.02"].merging(signedOut ? ["DEMO_\(name)_SIGNED_OUT": "1"] : [:]) { $1 })
        }

        func open(_ change: (inout MakerStart) -> Void = { _ in }) -> ACPFollowed {
            var start = MakerStart(folder: place.path("shop").path)
            change(&start)
            return ACPFollowed(program, start)
        }
    }

    @Test(arguments: [Maker.grok, .google]) func changesFilesAndAsksFirst(_ maker: Maker) async throws {
        let stage = Stage(maker), one = stage.open()
        try await one.turn("Please fix the discount codes")
        #expect(stage.place.read("shop/src/discount.ts")?.contains("WELCOME10") == true && stage.place.read("shop/src/cart.ts")?.contains("discounted(sum, code)") == true)
        let chat = one.chat
        #expect(try chat.call("Edited cart.ts").change?.added == 3 && chat.call("Created discount.ts").change?.isNew == true)
        #expect(chat.texts.first == "I'll start with how the total is made." && chat.texts.last?.hasPrefix("Discount codes work now.") == true && chat.ends == [.done])
        #expect(chat.events.contains { if case .asks(let question) = $0 { return question.kind == .change && question.changes.count == 1 } else { return false } })
        #expect(chat.events.contains { if case .todos(let list) = $0 { return list.count == 3 && list.allSatisfy { $0.state == .done } } else { return false } })
        #expect(chat.models?.list.first?.efforts.isEmpty == false && chat.modes?.list.count == 4)
        // Said no.
        one.answers = { .option($0.options.first { $0.kind == .rejectOnce }?.id ?? "") }
        try await one.turn("Run the tests")
        #expect(try one.chat.call("Run the tests").output == "You said no." && one.chat.ends.last == .done)
        await one.link.close()
        try await one.wait("the end") { $0.events.last == .closed(problem: nil) }
        // It comes back where it was.
        let id = try #require(chat.started.last), next = stage.open { $0.conversation = id }
        try await next.turn("Thanks")
        #expect(next.chat.started == [id] && next.chat.notices.isEmpty)
        await next.link.close()
    }

    @Test(arguments: [Maker.grok, .google]) func allItCanBeAskedFor(_ maker: Maker) async throws {
        let stage = Stage(maker), one = stage.open()
        defer { withExtendedLifetime(stage) {} }
        one.answers = { question in question.parts.isEmpty ? .option(question.options.first { $0.kind == .allowOnce }?.id ?? "") : .parts(Dictionary(uniqueKeysWithValues: question.parts.map { ($0.id, [$0.options[0].name, "and more"]) })) }
        try await one.turn("look at the chart")
        #expect(one.chat.calls.filter { $0.kind == .read && $0.picture != nil }.count == 2)
        try await one.turn("build it")
        #expect(try one.chat.call("Build the shop").output.hasSuffix("built in 8.1s\n"))
        try await one.turn("use two agents")
        #expect(one.chat.calls.filter { $0.kind == .helper && $0.state == .done && !$0.output.isEmpty }.count == 2)
        try await one.turn("search the web for it")
        #expect(one.chat.calls.last?.kind == .web)
        try await one.turn("any refund this week?")
        #expect(one.chat.calls.last?.server == "shop-admin" && one.chat.texts.last == "Three refunds this week, all under $30.")
        try await one.turn("ask me first")
        #expect(one.chat.texts.last == "Good. I'll go with: In the cart, and more; WELCOME10, and more.")
        try await one.turn("/compact")
        #expect(one.chat.items.last?.body == .note(.summarised))
        try await one.turn("reach the limit")
        guard case .limit(let words, let resets?) = one.chat.ends.last else { Issue.record("\(one.chat.ends)"); return }
        #expect(!words.contains("API error") && !words.contains("⚠") && abs(resets.timeIntervalSinceNow - 9_000) < 60)
        try await one.turn("leave it in the background")
        if maker == .grok { try await one.wait("the build") { $0.texts.last == "The build is done." && $0.ends.count == 10 } }
        #expect(one.chat.calls.allSatisfy { $0.state != .running })
        #expect(await one.link.send(MakerMessage("stop working")))
        try await one.wait("its end") { if case .closed(let problem)? = $0.events.last { return problem == "\(maker.program) stopped. It said: panicked at src/session.rs:42: something broke" } else { return false } }
        #expect(one.chat.ends.count == (maker == .grok ? 11 : 10) && one.chat.texts.last == "I'll have a look at")
    }

    @Test(arguments: [Maker.grok, .google]) func modelsModesAndStopping(_ maker: Maker) async throws {
        let stage = Stage(maker), one = stage.open { ($0.model, $0.effort, $0.mode) = (maker == .grok ? "grok-demo-fast" : "gemini-demo-flash", "low", "auto") }
        try await one.wait("a conversation") { !$0.started.isEmpty }
        #expect(one.chat.models?.effort == "low" && one.chat.models?.current?.contains("demo-f") == true && one.chat.modes?.current == "auto")
        one.answers = { _ in Issue.record("it asked"); return .cancel }
        try await one.turn("run the tests")
        #expect(one.chat.texts.last == "All 11 tests pass.")
        await one.link.set(mode: "default")
        try await one.wait("the mode") { $0.modes?.current == "default" }
        await one.link.set(model: maker == .grok ? "grok-demo-5" : "gemini-demo-pro", effort: "high")
        try await one.wait("the model") { $0.models?.effort == "high" }
        #expect(await one.link.send(MakerMessage("slowly")))
        try await one.wait("a step") { !$0.calls.filter { $0.kind == .command && $0.title == "Read the orders" }.isEmpty }
        // One takes it into the turn, the other when the turn is over.
        #expect(await one.link.send(MakerMessage("and mind the tax")) == (maker == .google))
        if maker == .google { try await one.wait("that it heard") { $0.texts.contains { $0.contains("and mind the tax") } } }
        await one.link.interrupt()
        try await one.wait("the stop") { $0.ends.last == .interrupted }
        #expect(one.chat.calls.allSatisfy { $0.state != .running } && one.chat.ends.count == 2)

        await one.link.set(mode: "plan")
        try await one.wait("the mode") { $0.modes?.current == "plan" }
        one.answers = { .parts([$0.parts.first?.id ?? "": ["Shorter"]]) }
        try await one.turn("Discount codes, please")
        #expect(one.chat.calls.last { $0.kind == .plan }?.detail.hasPrefix("# Discount codes") == true)
        #expect(one.chat.texts.last == (maker == .grok ? "I'll change the plan: Shorter." : "Here's the plan. Say the word and I'll start."))
        await one.link.close()
    }

    @Test(arguments: [Maker.grok, .google]) func whereItMayOnlyLook(_ maker: Maker) async throws {
        let stage = Stage(maker), one = stage.open { $0.onlyLooks = true }, before = stage.place.read("shop/src/cart.ts")
        one.answers = { _ in Issue.record("it asked"); return .cancel }
        try await one.turn("fix it")
        #expect(stage.place.read("shop/src/cart.ts") == before && one.chat.texts.last?.hasPrefix("I've only looked") == true)
        // Gemini's is started with a folder of Lanes' own, which names the project's files. It's gone afterwards.
        func own() -> [String] {
            let temporary = FileManager.default.temporaryDirectory
            return ((try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []).filter {
                $0.hasPrefix("lanes-looks-") && (try? String(contentsOf: temporary.appendingPathComponent($0 + "/.agents/agents/" + $0 + ".md"), encoding: .utf8))?.contains("\(stage.place.path("shop").path):\nsrc/cart.ts") == true
            }
        }
        #expect(own().count == (maker == .google ? 1 : 0))
        await one.link.close()
        #expect(own().isEmpty)
    }

    @Test(arguments: [Maker.grok, .google]) func howItIs(_ maker: Maker) async throws {
        let stage = Stage(maker)
        let check = await ACPEngine().check(stage.program)
        #expect(check.signedIn == true && check.problem == nil && check.models.count == (maker == .grok ? 2 : 3) && check.models[0].efforts.first?.id == "low" && !check.modes.isEmpty)
        if maker == .google { #expect(check.limits.map(\.name) == ["Last 5 hours", "This week"] && check.limits[0].usedPercent == 29) }
        stage.signedOut = true
        #expect(await ACPEngine().check(stage.program).signedIn == false)
        let one = stage.open()
        try await one.wait("that it's signed out") { $0.events == [.signInNeeded] }
        #expect(await one.link.send(MakerMessage("Hello")) == false)
        await one.link.close()
        // Not a program at all.
        var missing = stage.program
        missing.path = "/nowhere/\(maker.command)"
        #expect(await ACPEngine().check(missing).problem?.isEmpty == false)
        let none = ACPFollowed(missing, MakerStart(folder: "/"))
        try await none.wait("why") { if case .closed(let problem?)? = $0.events.last { return problem.hasPrefix("Couldn't start \(maker.program)") } else { return false } }
        #expect(await none.link.send(MakerMessage("Hello")) == false)
        await none.link.close()
    }
}
