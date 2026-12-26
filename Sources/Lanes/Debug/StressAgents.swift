import AppKit
import LanesCore

/// The part of `stress` that's about agents: new conversations with each, words, changing hands, asking beside,
/// several at one task and their results, projects, questions, stopping, starting again, programs that fall over.
///
/// Whatever is said has a number, "(n12)", noted in `said.txt` beside the action file. In the end each has to be in
/// its conversation, once, or in its box. `stressCheck` asks the same after a quit, and writes `check.txt`.
@MainActor
enum StressAgents {
    /// What `only` can name, and how rarely each happens: one step in so many.
    static let odds: KeyValuePairs = ["start": 120, "say": 40, "hands": 60, "beside": 220, "several": 500, "results": 110, "projects": 70, "stop": 90, "answer": 12]
    private static let most = 14
    private static let words = ["Write at length", "Fix the total", "Edit the page", "Use two agents", "Slowly, one after the other", "Run the tests", "Ask me first", "Search the web", "Look at the chart",
                                "In small pieces", "Reach the limit", "Lose the connection", "Stop working", "Say hello", "اكتب ملخصًا"]
    private static var said: [(id: UUID, number: Int)] = [], file: URL?

    static func begin(in folder: URL?) {
        guard file == nil, let folder else { return }
        file = folder.appendingPathComponent("said.txt")
        said = ((try? String(contentsOf: file!, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ")
            return parts.count > 1 ? UUID(uuidString: String(parts[0])).flatMap { id in Int(parts[1]).map { (id, $0) } } : nil
        }
        next = (said.map(\.number).max() ?? 0) + 1
    }

    private static var next = 1

    static func isNumbered(_ text: String) -> Bool { text.contains("(n") }

    private static func note(_ id: UUID, _ number: Int, _ how: String) {
        said.append((id, number))
        guard let file, let line = "\(id.uuidString) \(number) \(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) \(how)\n".data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: file) { _ = try? handle.seekToEnd(); try? handle.write(contentsOf: line); try? handle.close() } else { try? line.write(to: file) }
    }

    /// Says something, and notes in which conversation.
    private static func say(_ words: String, _ how: String, _ send: (String) -> UUID?) {
        let number = next
        next += 1
        if let id = send("\(words) (n\(number))") { note(id, number, "\(how): \(words)") }
    }

    /// As a person does it: written in the box, where it's kept, and then sent, with whatever came back to the box.
    private static func write(_ words: String, _ how: String, to id: UUID, _ model: AppModel) {
        say(words, how) { words in
            let chat = model.chat(id)
            chat.draft = chat.draft.isEmpty ? words : chat.draft + "\n\n" + words
            model.drafts.save()
            model.sendWritten(id)
            return id
        }
    }

    static func step(_ kind: String, _ model: AppModel, _ random: inout some RandomNumberGenerator) {
        let folder = model.paths.home.appendingPathComponent("projects/" + ["p1", "p2", "p3", "p4", "shop", "api"].randomElement(using: &random)!, isDirectory: true)
        let account = model.signedInAccounts.first?.id, maker = Maker.allCases.randomElement(using: &random)!, text = words.randomElement(using: &random)!
        let open = model.records.filter { $0.kind == .claude && model.isRunning($0.id) }, one = open.randomElement(using: &random)
        // A person has a dozen open, not a hundred.
        if open.count > most, let one { model.stop(one.id); return }
        switch kind {
        case "start":
            say(text, "start") { words in maker == .claude ? account.flatMap { model.startSession(accountId: $0, folder: folder, remoteControl: false, message: words)?.id } : model.startMaker(maker, folder: folder, message: words)?.id }
        case "say":
            // Now and then one that isn't running, which it begins again for.
            let quiet = Int.random(in: 0..<4, using: &random) == 0 ? model.records.filter { model.chats[$0.id] != nil && $0.kind == .claude }.randomElement(using: &random) : nil
            if let id = (quiet ?? one)?.id { write(text, "say", to: id, model) }
        case "hands":
            guard let one else { return }
            model.choose(MakerChoice(maker: maker, account: maker == .claude ? (one.hasClaude ? one.accountId : account) : nil), for: one.id)
            // The mind is changed as often as not.
            if Bool.random(using: &random) { write(text, "to \(maker.rawValue)", to: one.id, model) }
        case "beside": if let one, let helper = model.helpers(for: one.id).randomElement(using: &random) { say(text, "beside") { model.askBeside(helper, $0, from: one.id) } }
        case "several":
            guard model.together.preparing == nil, model.together.runs.count < 5 else { return }
            let picks = Maker.allCases.shuffled(using: &random).prefix(Int.random(in: 2...4, using: &random)).map { AgentPick(maker: $0, account: $0 == .claude ? account : nil) }.filter(model.canStart)
            let number = next, order = StartOrder(folder: model.paths.home.appendingPathComponent("projects/shop", isDirectory: true), picks: picks, text: "\(text) (n\(number))", copy: .head)
            next += 1
            Task {
                guard await model.startTogether(order), let run = model.together.runs.first(where: { $0.task == order.text }) else { return }
                for seat in run.seats where seat.problem == nil { note(seat.id, number, "several: \(text)") }
            }
        case "results":
            guard let run = model.together.runs.randomElement(using: &random), let seat = run.seats.randomElement(using: &random) else { return }
            switch Int.random(in: 0..<6, using: &random) {
            case 0: model.compare(run.id)
            case 1: model.showTogether(run.id)
            case 2: Task { await model.keep(seat.id) }
            case 3: Task { await model.undoKept(run) }
            case 4: Task { await model.mix(run, into: seat.id) }
            default: if let leaving = model.together.leaving[run.id] { Task { await model.remove(leaving, of: run) } } else { Task { await model.leave([seat], of: run) } }
            }
        case "projects":
            guard let project = model.projects?.randomElement(using: &random) else { return }
            let conversation = model.conversation(of: project)
            switch Int.random(in: 0..<8, using: &random) {
            case 0: model.openPage(.projects)
            case 1: model.openProject(project.id)
            case 2: model.openOverview(project.id, at: OverviewTab.allCases.randomElement(using: &random)!)
            case 3: say(text, "new chat") { model.newChat(in: project.id, message: $0) }
            case 4, 5: if let conversation { write("Plan the launch", "project", to: conversation, model) } else { say("Plan the launch", "begins") { model.beginProject(project.id, saying: $0) } }
            case 6: if let chat = model.chats(in: project).randomElement(using: &random) { model.openChat(chat.id, in: project); model.setResolved(chat.id, Bool.random(using: &random)) }
            default: model.setPaused(project.id, !project.paused)
            }
        case "stop":
            guard let one else { return }
            switch Int.random(in: 0..<4, using: &random) {
            case 0: model.stop(one.id)
            case 1: model.restart(one.id)
            case 2: if one.maker != .claude { model.interruptMaker(one.id) }
            // The program falls over.
            default: if let pid = one.maker == .claude ? model.terminals[one.id]?.pid : model.crew.sessions[one.id]?.pid { kill(pid, SIGKILL) }
            }
        case "answer": answer(model, &random)
        default: break
        }
    }

    private static func answer(_ model: AppModel, _ random: inout some RandomNumberGenerator) {
        for session in model.crew.open {
            guard let asked = session.asked.first else { continue }
            if let option = asked.options.randomElement(using: &random) { model.answer(asked, .option(option.id), in: session.id); continue }
            model.answer(asked, asked.parts.isEmpty ? .cancel : .parts(Dictionary(asked.parts.map { ($0.id, [$0.options.first?.id ?? "Yes"]) }) { a, _ in a }), in: session.id)
        }
        for session in model.runningClaudeSessions where model.activity(of: session.id).needsYou { session.terminal.send(txt: "\r") }
    }

    /// Everything that's on its way gets there, and then each number is looked for.
    static func finish(_ model: AppModel) async -> String {
        var random = SystemRandomNumberGenerator()
        for project in model.projects ?? [] where project.paused { model.setPaused(project.id, false) }
        let end = Date().addingTimeInterval(20)
        while Date() < end, !model.crew.handing.isEmpty || model.together.preparing != nil || model.chats.values.contains(where: { $0.keysTaken || $0.going != nil }) {
            answer(model, &random)
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        return await check(model)
    }

    static func check(_ model: AppModel) async -> String {
        var lost: [String] = [], twice: [String] = [], gone = 0, found = 0
        for (id, numbers) in Dictionary(grouping: said, by: \.id) {
            guard let record = model.record(id) else { gone += numbers.count; continue }
            let items = await model.allItems(id).compactMap { if case .user(let text, _) = $0.body { text } else { nil } }, chat = model.chat(id)
            let box = [chat.draft, chat.going ?? "", chat.inPrompt?.text ?? ""] + chat.outbox + chat.passing.map(\.text)
            for (_, number) in numbers {
                let mark = "(n\(number))", heard = items.count { $0.contains(mark) }, waits = box.contains { $0.contains(mark) }
                // Claude Code at work keeps what's typed to it until it comes to it, and only then writes it down.
                if heard == 0, !waits, !chat.onTheWay.contains(where: { $0.text.contains(mark) }) { lost.append("n\(number) in \(record.maker.rawValue) \(id.uuidString.prefix(8))") } else { found += 1 }
                if heard > 1 || heard == 1 && waits { twice.append("n\(number) in \(record.maker.rawValue) \(id.uuidString.prefix(8)) (\(heard)\(waits ? " and the box" : ""))") }
            }
        }
        var unlike: [String] = []
        for (id, chat) in model.crew.chats where chat.loaded {
            chat.save()
            // (What was under way when Lanes fell over is over, and only the file still says otherwise.)
            if !chat.log.load().map(\.ended).elementsEqual(chat.items.map(\.ended), by: isSame) { unlike.append(String(id.uuidString.prefix(8))) }
        }
        return "said \(said.count), found \(found)" + (gone > 0 ? ", \(gone) in conversations that are gone" : "") + (lost.isEmpty ? "" : "; LOST: " + lost.joined(separator: ", "))
            + (twice.isEmpty ? "" : "; TWICE: " + twice.joined(separator: ", ")) + (unlike.isEmpty ? "" : "; NOT AS SAVED: " + unlike.joined(separator: ", "))
            + "; \(model.records.count) conversations, \(model.records.count { model.isRunning($0.id) }) running, \(model.together.runs.count) shared tasks"
    }

    /// The same, but for its times: a file keeps a little less of those.
    private static func isSame(_ a: ChatItem, _ b: ChatItem) -> Bool {
        guard case .tool(let one) = a.body, case .tool(let other) = b.body else { return a.id == b.id && a.body == b.body }
        return a.id == b.id && one.state == other.state && one.title == other.title && one.output == other.output
    }
}
