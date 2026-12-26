import Foundation

/// Talks to the makers' agents that speak the open Agent Client Protocol over their input and output.
public struct ACPEngine: MakerEngine {
    public init() {}

    public func open(_ program: MakerProgram, _ start: MakerStart) -> any MakerLink { ACPLink(program, start) }

    public func check(_ program: MakerProgram) async -> MakerCheck { await check(program, patience: 25) }

    func check(_ program: MakerProgram, patience: TimeInterval) async -> MakerCheck {
        program.maker == .grok ? await checkGrok(program, patience) : await checkAntigravity(program)
    }

    /// Its greeting has all of it: the models with their efforts, and whether there's a sign-in to use.
    private func checkGrok(_ program: MakerProgram, _ seconds: TimeInterval) async -> MakerCheck {
        let dialect = ACPDialect.of(program.maker)
        let process = LineProcess(program.path, dialect.arguments, environment: program.environment, folder: FileManager.default.temporaryDirectory.path)
        do { try process.start() } catch { return MakerCheck(problem: "Couldn't start \(program.maker.program): \(error.localizedDescription)") }
        process.send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ACPTalk.hello(dialect, version: ACPLink.version)])
        let patience = Task { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); await process.close() }
        defer { patience.cancel() }
        var check = MakerCheck(problem: "\(program.maker.program) didn't answer.")
        for await line in process.lines {
            guard let message = ACPLink.read(line), message.whole("id") == 1, message["method"] == nil else { continue }
            guard let result = message.object("result") else { break }
            var translator = ACPTranslator(dialect: dialect, folder: "")
            translator.introduced(result)
            check = MakerCheck(signedIn: result.object("_meta").flatMap { $0.keys.contains("defaultAuthMethodId") ? $0.text("defaultAuthMethodId") != nil : nil }, models: translator.models, modes: dialect.modes)
            break
        }
        await process.close()
        return check
    }

    /// Its own commands say it: `agy login --status`, `agy models` and `agy usage`.
    private func checkAntigravity(_ program: MakerProgram) async -> MakerCheck {
        func run(_ arguments: [String]) async -> ProcessOutput? { try? await ProcessRunner.run(program.path, arguments, environment: program.environment, timeout: 30).get() }
        guard let status = await run(["login", "--status"]), !status.timedOut else { return MakerCheck(problem: "\(program.maker.program) didn't answer.") }
        var check = MakerCheck(signedIn: status.exitCode == 0, modes: ACPDialect.antigravity.modes.filter { $0.id != "auto" })
        guard status.exitCode == 0 else { return check }
        if (status.stdoutText + status.stderrText).contains("API key") { check.plan = "Gemini API key" }
        async let models = run(["models"]), usage = run(["usage", "--json"])
        if let models = await models, models.exitCode == 0 { check.models = Self.models(models.stdoutText) }
        if let usage = await usage, usage.exitCode == 0 { check.limits = Self.limits(usage.stdout) }
        return check
    }

    /// "gemini-4-neon-high   Gemini 4 Neon (High)": one line for each model and effort.
    static func models(_ text: String) -> [MakerModel] {
        var models: [MakerModel] = []
        for line in text.split(separator: "\n") {
            guard let match = String(line).wholeMatch(of: #/([A-Za-z0-9][\w.\-/:]*)(?:\t+| {2,})(\S.*?)\s*/#) else { continue }
            let whole = String(match.1), cut = whole.lastIndex(of: "-"), effort = cut.flatMap { ACPEffort.known(String(whole[whole.index(after: $0)...])) }
            let id = effort == nil ? whole : String(whole[..<cut!]), name = String(match.2).replacingOccurrences(of: effort == nil ? #"$^"# : #" \([^()]*\)$"#, with: "", options: .regularExpression)
            if let index = models.firstIndex(where: { $0.id == id }) { models[index].efforts = ACPEffort.sorted(models[index].efforts + [effort].compactMap { $0 }) } else { models.append(MakerModel(id: id, name: name, efforts: [effort].compactMap { $0 })) }
        }
        return models
    }

    /// How much is left of each limit, wherever it is in the answer.
    static func limits(_ data: Data) -> [MakerLimit] {
        var found: [MakerLimit] = [], groups: [String?] = []
        func look(_ value: Any) {
            if let list = value as? [Any] { return list.forEach(look) }
            guard let row = value as? ACPObject else { return }
            let left = row.number("remaining_fraction").map { $0 * 100 } ?? row.number("remaining_percentage") ?? row.number("remaining_percent")
            let group = row.text(["group", "group_name", "model"]), window = row.text(["limit", "window", "name"]).map(window)
            if let left, let name = [group, window.map { group == nil ? $0 : $0.prefix(1).lowercased() + $0.dropFirst() }].compactMap({ $0 }).joined(separator: ", ").nonEmpty {
                groups.append(group)
                found.append(MakerLimit(id: name, name: name, usedPercent: min(100, max(0, 100 - left)), resetsAt: row.text(["reset_time", "resets_at", "reset"]).flatMap(ChatTranscript.date)))
            } else { row.keys.sorted().forEach { look(row[$0]!) } }
        }
        if let read = try? JSONSerialization.jsonObject(with: data) { look(read) }
        // Which models a limit is for says nothing where all of them are for the same.
        guard let group = groups.first ?? nil, groups.allSatisfy({ $0 == group }) else { return found }
        return found.map { limit in
            var limit = limit
            let rest = limit.name.dropFirst(group.count + 2)
            if !rest.isEmpty { limit.name = rest.prefix(1).uppercased() + rest.dropFirst() }
            return limit
        }
    }

    /// How long a limit counts for, in the words every agent's have here.
    private static func window(_ name: String) -> String {
        let said = name.lowercased()
        return said.contains("5") && said.contains("hour") ? "Last 5 hours" : said.contains("week") || said.contains("7") && said.contains("day") ? "This week" : said.contains("daily") || said == "day" ? "Today" : name
    }
}

/// One conversation with an agent's program: moves lines between it and `ACPTalk`, which knows what they mean.
actor ACPLink: MakerLink {
    nonisolated var events: AsyncStream<MakerEvent> { feed.events }
    nonisolated var pid: Int32? { process.pid }
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    private nonisolated let feed = MakerFeed()
    private nonisolated let process: LineProcess
    private var talk: ACPTalk
    private var closing: Date?
    private var waking: Task<Void, Never>?
    /// Messages sent before it was ready.
    private var early: [CheckedContinuation<Void, Never>] = []
    /// A folder of Lanes' own that it was started with.
    private let ownFolder: URL?
    /// The person is asked whether the project may start programs of its own.
    private var trusting: CheckedContinuation<Bool, Never>?

    init(_ program: MakerProgram, _ start: MakerStart) {
        let dialect = ACPDialect.of(program.maker), own = FileManager.default.temporaryDirectory.appendingPathComponent("lanes-looks-\(UUID().uuidString)", isDirectory: true)
        let more = start.onlyLooks ? dialect.lookingArguments(own) : []
        ownFolder = more.isEmpty ? nil : own
        talk = ACPTalk(dialect: dialect, start: start, version: Self.version, files: .disk)
        process = LineProcess(program.path, dialect.arguments + more, environment: program.environment, folder: start.folder)
        // Reading a project's folder and starting a program take a moment, and whoever opens it is the window.
        Task { await self.listen(program.maker, start.folder, dialect, GrokSessions.held(program, start.conversation)) }
    }

    /// Starts the program. What went wrong, when it can't.
    private func begin(_ maker: Maker, _ folder: String, _ dialect: ACPDialect) -> String? {
        if let ownFolder { do { try dialect.prepareLooking(folder, ownFolder) } catch { return "Couldn't prepare \(maker.program) to only look: \(error.localizedDescription)" } }
        do { try process.start() } catch { return "Couldn't start \(maker.program): \(error.localizedDescription)" }
        return nil
    }

    static func read(_ line: Data) -> ACPObject? { (try? JSONSerialization.jsonObject(with: line)) as? ACPObject }

    /// Before it starts: what the project would start with it, unless the person has let it already.
    private func isTrusted(_ maker: Maker, _ dialect: ACPDialect) async -> Bool {
        guard dialect.startsWhatProjectsSetUp else { return true }
        let start = talk.start
        var said: Set<String> = []
        while closing == nil {
            // Once more after each yes: it was for what was there then.
            let found = ProjectPrograms.look(in: [start.folder] + start.folders).filter { !said.contains($0.mark) && start.trust?.knows($0.mark) != true }
            guard !found.isEmpty else { return true }
            tell([.asks(ProjectPrograms.question(found, maker, start.folder))])
            let yes = await withCheckedContinuation { trusting = $0 }
            tell([.settled(question: ProjectPrograms.question)])
            guard yes else { return false }
            said.formUnion(found.map(\.mark))
            start.trust?.add(found.map(\.mark))
        }
        return true
    }

    private func trust(_ yes: Bool) {
        trusting?.resume(returning: yes)
        trusting = nil
    }

    /// - Parameter held: files its program keeps open while it has the conversation open.
    private func listen(_ maker: Maker, _ folder: String, _ dialect: ACPDialect, _ held: [String]) async {
        let isTrusted = await isTrusted(maker, dialect)
        let problem = closing != nil ? nil : isTrusted ? begin(maker, folder, dialect) : "\(maker.name) can't work here without starting this project's own programs, so it didn't start."
        guard closing == nil, problem == nil else {
            tell(talk.over(problem: problem, Date()))
            feed.finish()
            return removeOwnFolder()
        }
        talk.begin(Date())
        tell(OpenFile.warning(maker, held))
        for await line in process.lines {
            guard let message = Self.read(line) else { continue }
            tell(talk.take(message, now: Date()))
            // What it had still to say when Lanes closed it is taken in, but not for long.
            if talk.phase == .over || closing.map({ Date().timeIntervalSince($0) > 3 }) == true { break }
        }
        // It ended by itself, unless Lanes closed it or gave up on it.
        let last = closing == nil ? Self.lastWords(process.problem) : nil
        tell(talk.over(problem: closing != nil ? nil : "\(maker.program) stopped." + (last.map { " It said: \($0)" } ?? ""), Date()))
        feed.finish()
        waking?.cancel()
        if closing == nil { await process.close() }
        removeOwnFolder()
    }

    private func removeOwnFolder() { if let ownFolder { try? FileManager.default.removeItem(at: ownFolder) } }

    /// The end of what it wrote to its error output, when that's for people.
    static func lastWords(_ text: String) -> String? {
        ChatTranscript.plain(text).split(separator: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0.range(of: #"^\S*\d\d:\d\d:\d\d|\b(DEBUG|INFO|TRACE)\b"#, options: .regularExpression) == nil }
            .map { String($0.trimmingCharacters(in: .whitespaces).prefix(300)) }
    }

    /// Passes on what came of something, both ways.
    private func tell(_ said: [MakerEvent]) {
        for message in talk.sending() { process.send(message) }
        for event in said { feed.yield(event) }
        // One that never stops talking doesn't put off what's due.
        if let due = talk.wakeAt, due <= Date() { return tell(talk.wake(Date())) }
        if ![.opening, .settling].contains(talk.phase), !early.isEmpty { early.forEach { $0.resume() }; early = [] }
        waking?.cancel()
        guard let wakeAt = talk.wakeAt else { return }
        waking = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(0, wakeAt.timeIntervalSinceNow) * 1_000_000_000) + 1_000_000)
            guard !Task.isCancelled else { return }
            self.tell(self.talk.wake(Date()))
            // Not in this task: `tell` has just cancelled it.
            if self.talk.phase == .over { Task { await self.process.close() } }
        }
    }

    func send(_ message: MakerMessage) async -> Bool {
        if [.opening, .settling].contains(talk.phase) { await withCheckedContinuation { early.append($0) } }
        let (went, events) = talk.send(message.text, message.files.compactMap { ACPAttachment.block($0, pictures: talk.takesPictures) }, now: Date())
        tell(events)
        return went
    }

    func interrupt() async { tell(talk.interrupt(Date())) }
    func answer(_ question: String, _ answer: MakerAnswer) async {
        if question == ProjectPrograms.question { return trust(answer == .option(ProjectPrograms.yes)) }
        tell(talk.answer(question, answer, now: Date()))
    }
    func set(model: String, effort: String?) async { tell(talk.set(model: model, effort: effort, now: Date())) }
    func set(mode: String) async { tell(talk.set(mode: mode, now: Date())) }

    func close() async {
        closing = closing ?? Date()
        trust(false)
        await process.close()
        removeOwnFolder()
    }
}
