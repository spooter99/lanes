import Foundation

/// The saved conversations of the agents that speak ACP: `session/list`, and `session/load`'s replay.
extension ACPEngine {
    public func earlier(_ program: MakerProgram) async -> [MakerConversation]? {
        guard var agent = await ACPAsk(program) else { return nil }
        guard agent.lists else { await agent.close(); return [] }
        var found: [MakerConversation] = [], next: String?, answered = false
        for _ in 0..<10 {
            guard case .result(let page) = await agent.ask("session/list", next.map { ["cursor": $0] } ?? [:]) else { break }
            answered = true
            found += page.objects("sessions").compactMap(Self.conversation)
            next = page.text("nextCursor")
            if next == nil || found.count >= 400 { break }
        }
        await agent.close()
        return answered ? found : nil
    }

    static func conversation(_ session: ACPObject) -> MakerConversation? {
        // They name one from its first message on: without a name, nothing was ever said in it.
        guard let id = session.text("sessionId")?.nonEmpty, let folder = session.text("cwd")?.nonEmpty, let title = session.text("title")?.nonEmpty else { return nil }
        return MakerConversation(id: id, title: MakerConversation.title(title, folder: folder), folder: folder,
                                 lastActive: session.text("updatedAt").flatMap(ChatTranscript.date) ?? .distantPast)
    }

    public func past(_ conversation: MakerConversation, _ program: MakerProgram) async -> MakerPast {
        // Grok's `session/load` makes the conversation look used just now, and its own file has the same updates.
        if program.maker == .grok, let all = GrokSessions.all(program.environment) {
            guard let folder = GrokSessions.folder(of: conversation.id, in: all) else { return MakerPast(trouble: .gone) }
            return GrokSessions.past(conversation, in: folder)
        }
        guard var agent = await ACPAsk(program) else { return MakerPast(trouble: .failed("\(program.maker.program) didn't answer.")) }
        var translator = Self.reader(program.maker, conversation)
        let answer = await agent.ask("session/load", ["sessionId": conversation.id, "cwd": conversation.folder, "mcpServers": [Any]()], patience: 120) { _ = translator.take($0, now: conversation.lastActive) }
        await agent.close()
        switch answer {
        case .result:
            var past = MakerPast(items: Self.items(&translator, conversation))
            past.shorten()
            return past
        case .failed(let error):
            let words = ACPProblem.plain(error.text("message") ?? "")
            let gone = error.whole("code") == -32002 || error.object("data")?.text("code") == "FS_NOT_FOUND" || words.lowercased().contains("not found")
            return MakerPast(trouble: gone ? .gone : .failed("\(program.maker.program) couldn't read it" + (words.isEmpty ? "." : ": \(words)")))
        case .none: return MakerPast(trouble: .failed("\(program.maker.program) didn't answer."))
        }
    }

    /// Its names for what was said are the same each time it's read.
    fileprivate static func reader(_ maker: Maker, _ conversation: MakerConversation, dated: Bool = false) -> ACPTranslator {
        let count = Counter()
        var translator = ACPTranslator(dialect: .of(maker), folder: conversation.folder) { "past-\(count.next())" }
        translator.opened(conversation.id)
        translator.replays(dated: dated)
        return translator
    }

    fileprivate static func items(_ translator: inout ACPTranslator, _ conversation: MakerConversation) -> [ChatItem] {
        let maker = translator.dialect.maker
        guard case .history(let items)? = translator.replayed(conversation.lastActive).first else { return [] }
        return MakerPast.tidy(items, of: maker, at: conversation.lastActive)
    }

    private final class Counter {
        private var last = 0
        func next() -> Int { last += 1; return last }
    }
}

/// Grok Build's own record of a conversation, as its guide describes it (~/.grok/docs/user-guide/17-sessions.md):
/// `sessions/<folder>/<id>/updates.jsonl` has the ACP updates that `session/load` would replay. It's only read.
enum GrokSessions {
    /// Where it keeps them. nil when it has never kept any.
    static func all(_ environment: [String: String]) -> URL? {
        guard let home = environment["GROK_HOME"]?.nonEmpty ?? environment["HOME"].map({ $0 + "/.grok" }) else { return nil }
        let sessions = URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("sessions", isDirectory: true)
        return isFolder(sessions) ? sessions : nil
    }

    static func folder(of id: String, in all: URL) -> URL? {
        guard !id.isEmpty, !id.contains("/"), !id.hasPrefix(".") else { return nil }
        return ((try? FileManager.default.contentsOfDirectory(atPath: all.path)) ?? []).lazy
            .map { all.appendingPathComponent($0, isDirectory: true).appendingPathComponent(id, isDirectory: true) }.first(where: isFolder)
    }

    private static func isFolder(_ place: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: place.path, isDirectory: &isFolder) && isFolder.boolValue
    }

    /// The files a Grok holds while it has a conversation open. The others' aren't known.
    static func held(_ program: MakerProgram, _ conversation: String?) -> [String] {
        guard program.maker == .grok, let conversation, let folder = all(program.environment).flatMap({ folder(of: conversation, in: $0) }) else { return [] }
        return ["events.jsonl", "updates.jsonl"].map { folder.appendingPathComponent($0).path }
    }

    /// The end of a very long one is what's read.
    static func past(_ conversation: MakerConversation, in folder: URL, most: Int = 64 << 20) -> MakerPast {
        guard let (data, isCut) = end(of: folder.appendingPathComponent("updates.jsonl"), most) else {
            return MakerPast(trouble: .failed("Grok's record of it couldn't be read."))
        }
        var translator = ACPEngine.reader(.grok, conversation, dated: true)
        for line in data.split(separator: UInt8(ascii: "\n")).dropFirst(isCut ? 1 : 0) {
            autoreleasepool {
                guard let update = ACPLink.read(Data(line)) else { return }
                let said = update.object("params")?.object("_meta")?.number("agentTimestampMs").map { $0 / 1000 } ?? update.number("timestamp")
                // One that's out of all proportion isn't a time: sums with it would end Lanes.
                _ = translator.take(update, now: said.flatMap { abs($0) < 1e12 ? Date(timeIntervalSince1970: $0) : nil } ?? conversation.lastActive)
            }
        }
        // While a Grok has it open, it holds the list of what happens in it.
        var past = MakerPast(items: ACPEngine.items(&translator, conversation), isCut: isCut,
                             isOpenElsewhere: ["events.jsonl", "updates.jsonl"].contains { OpenFile.isOpen(folder.appendingPathComponent($0).path, by: Maker.grok.command) })
        past.shorten()
        return past
    }

    /// Read into memory, not mapped there: Grok can write the file anew meanwhile, and a mapped one that gets shorter ends
    /// Lanes. Only a file: a pipe would hold it up for ever.
    private static func end(of file: URL, _ most: Int) -> (data: Data, isCut: Bool)? {
        let descriptor = open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var about = stat()
        guard fstat(descriptor, &about) == 0, about.st_mode & S_IFMT == S_IFREG else { return nil }
        let isCut = about.st_size > most
        if isCut { guard (try? handle.seek(toOffset: UInt64(about.st_size) - UInt64(most))) != nil else { return nil } }
        guard let data = try? handle.read(upToCount: most) else { return about.st_size == 0 ? (Data(), false) : nil }
        return (data, isCut)
    }
}

/// An agent's program, started only to be asked something: no conversation is worked in, and nothing goes to a model.
private struct ACPAsk {
    enum Answer { case result(ACPObject), failed(ACPObject), none }

    private let process: LineProcess, dialect: ACPDialect
    private var lines: AsyncStream<Data>.Iterator
    private var last = 0
    private var signIn: String?
    private(set) var lists = false

    /// nil when it doesn't start or answer.
    init?(_ program: MakerProgram) async {
        dialect = .of(program.maker)
        process = LineProcess(program.path, dialect.arguments, environment: program.environment, folder: FileManager.default.temporaryDirectory.path)
        lines = process.lines.makeAsyncIterator()
        guard (try? process.start()) != nil else { return nil }
        guard case .result(let hello) = await once("initialize", ACPTalk.hello(dialect, version: ACPLink.version), 30, { _ in }) else { await process.close(); return nil }
        lists = hello.object("agentCapabilities")?.object("sessionCapabilities")?["list"] is ACPObject
        signIn = hello.object("_meta")?.text("defaultAuthMethodId")
    }

    mutating func ask(_ method: String, _ params: ACPObject, patience: TimeInterval = 30, heard: (ACPObject) -> Void = { _ in }) async -> Answer {
        let answer = await once(method, params, patience, heard)
        guard case .failed(let error) = answer, ACPProblem.isSignedOut(error), let known = signIn, dialect.quietSignIns.contains(known) else { return answer }
        // Its own sign-in is there, and it only wants to be told to use it.
        signIn = nil
        guard case .result = await once("authenticate", ["methodId": known], 30, { _ in }) else { return answer }
        return await once(method, params, patience, heard)
    }

    private mutating func once(_ method: String, _ params: ACPObject, _ patience: TimeInterval, _ heard: (ACPObject) -> Void) async -> Answer {
        last += 1
        process.send(["jsonrpc": "2.0", "id": last, "method": method, "params": params])
        let timer = Task { [process] in try await Task.sleep(nanoseconds: UInt64(patience * 1_000_000_000)); process.endNow() }
        defer { timer.cancel() }
        while let line = await lines.next() {
            guard let message = ACPLink.read(line) else { continue }
            if message["method"] != nil {
                // There's nobody to put a question to.
                if let request = message["id"], !(request is NSNull) { process.send(["jsonrpc": "2.0", "id": request, "error": ["code": -32601, "message": "Lanes is only reading."]]) } else { heard(message) }
            } else if message.whole("id") == last {
                return message.object("error").map { .failed($0) } ?? .result(message.object("result") ?? [:])
            }
        }
        return .none
    }

    func close() async { await process.close() }
}
