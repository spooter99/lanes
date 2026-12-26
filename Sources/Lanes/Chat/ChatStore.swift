import AppKit
import Observation
import LanesCore

/// What the panel beside the chat shows.
enum PanelContent: Equatable {
    /// What belongs to the conversation: Remote Control, what was made here, its files.
    case inside
    /// A page, document, picture or code file.
    case file(ArtifactLink)
    /// Every file changed in the conversation, or one of them.
    case changes(String?)
    /// One of Claude's replies, large and calm, for reading.
    case reading(id: String, String)
    /// Something Claude left running in the background.
    case task(id: String, title: String)
    /// A site running on this Mac.
    case site(URL)
    /// A helper's own conversation, from its file.
    case helper(file: String, title: String)
    /// A project's chats, context, instructions and memory, beside its own conversation.
    case overview
    /// One of a project's chats, with its writing box.
    case chat(UUID)
}

/// One conversation's chat: what's read from its file, what's being written, and what's open
/// beside it. It only reads; sending goes through the session's own terminal.
@MainActor
@Observable
final class ChatStore: Identifiable {
    let id: UUID
    private(set) var entries: [ChatEntry] = []
    private(set) var changes: [FileChange] = []
    /// The first read is done (there may still be nothing to show).
    private(set) var loaded = false
    /// Messages sent but not in the conversation's file yet.
    private(set) var pending: [Pending] = [] { didSet { written() } }
    /// Messages waiting for Claude Code to be ready (it's starting, or asking something first).
    var outbox: [String] = [] { didSet { written() } }
    /// Messages from the moment another agent was asked to take over until one has the conversation, the oldest first.
    var passing: [Passing] = [] { didSet { written() } }
    struct Passing: Equatable, Identifiable {
        let id = UUID()
        let text: String
        /// Who it's for; nil for whoever has the conversation by then.
        var to: MakerChoice?
    }
    /// The message another maker's program is being given now: it may have it already.
    var going: String? { didSet { written() } }
    /// Part of the chat now, for the agent that takes over to read, and still being written down there.
    var settling: [String] = [] { didSet { written() } }
    /// Words typed into Claude Code's prompt, until Return sends them.
    @ObservationIgnored var inPrompt: InPrompt? { didSet { written() } }
    @MainActor
    final class InPrompt {
        let text: String
        private(set) weak var session: TerminalSession?
        /// Claude Code has had time to take them in.
        var returnDue = false
        init(text: String, session: TerminalSession) { (self.text, self.session) = (text, session) }
    }
    /// Lanes itself is at Claude Code's keyboard (emptying its prompt, asking on the side): messages wait.
    @ObservationIgnored var keysTaken = false
    @ObservationIgnored var interruptedAt = Date.distantPast
    /// Raised to put the cursor back in the writing box.
    var focusRequests = 0
    var draft = "" { didSet { if draft != oldValue { written() } } }
    var panel: PanelContent? { didSet { if let panel { keepOpen(panel, afresh: oldValue == nil) } } }
    /// It's a project's: the Overview belongs beside it, as the first tab.
    var hasOverview = false
    /// There's room for the panel beside the chat, and without it: the Overview was asked for over the chat.
    var roomBeside = true
    var overviewOver = false
    /// Everything opened in the panel since it came up, as its tabs.
    private(set) var opened: [PanelContent] = []
    var openSteps: Set<String> = []
    /// The entry to go to, by its id; the chat goes there and clears it.
    var goTo: String?
    /// What ⌘F looks for here, while its bar is open.
    var finding: String?
    /// Raised to put the cursor in that bar.
    var findRequests = 0
    /// The entry it's on.
    var found: String?
    /// A step was just opened or closed: the page stays where it is, even at the end.
    @ObservationIgnored var staysPutUntil = Date.distantPast
    /// What Claude Code asks now, and answering it.
    let desk = QuestionDesk()
    /// Claude Code's own terminal, opened over the chat.
    var terminalShown = false { didSet { if !terminalShown { screen = nil } } }
    /// The command whose screen that is.
    private(set) var screen: Screen?
    struct Screen: Equatable {
        let command: String
        /// What to do there, when Lanes knows.
        var about: String?
    }
    /// The message the person went back to, on Claude Code's own screen: what comes after it is out of
    /// the conversation once they write again.
    var wentBackTo: String?
    /// The one they asked to go back to, before that screen came up.
    @ObservationIgnored var goingBackTo: String?
    /// How many entries show; earlier ones wait behind a button.
    var shown = ChatStore.page
    static let page = 50
    /// Files going with the message being written.
    var files: [URL] = [] { didSet { if files != oldValue { written() } } }
    /// What's been said about lines Claude changed, waiting to go together, and the one being written.
    var comments: [LineComment] = [] { didSet { if comments != oldValue { written() } } }
    var commenting: Commenting?
    struct Commenting: Equatable {
        let path: String
        let index: Int
        /// The comment being changed, rather than a new one.
        var id: UUID?
        var words = ""
    }
    /// Called with whatever is written and not sent, and with what's on its way, each time that changes.
    @ObservationIgnored var onWriting: ((Draft, [DraftBook.Sent]) -> Void)?
    /// News of a project's chats couldn't be told here.
    @ObservationIgnored var onNewsBack: (() -> Void)?
    /// Questions asked on the side, and whether they show.
    var side: [SideExchange] = []
    var sideShown = false
    var sideDraft = ""
    /// Raised to put the cursor in that box.
    var sideRequests = 0
    /// What goes on in the background, and Claude's own list.
    private(set) var tasks: [SideTask] = []
    private(set) var todos: [TodoItem] = []
    /// The sites that commands in the background said they serve, by task.
    private(set) var sites: [String: URL] = [:]
    @ObservationIgnored private var sitesLooked = Date.distantPast
    /// Which of the two is open above the writing box.
    var openList: OpenList?
    enum OpenList { case tasks, todos }
    /// How freely Claude Code acts, as its own screen says.
    var mode: PermissionMode?
    /// The reply being written, and how much of it shows so far.
    private(set) var live: LiveText? {
        didSet {
            if isWriting != (live != nil) { isWriting = live != nil }
            if live?.text != oldValue?.text { liveLength = live?.text.count ?? 0 }
        }
    }
    @ObservationIgnored private var liveLength = 0
    /// There is one. What only needs to know that isn't drawn again with every word.
    private(set) var isWriting = false
    private(set) var typed = 0
    /// That reply's place in the conversation's file: it takes over once the words have caught up.
    private(set) var held: String?
    /// Entries that came while the person watched: they fade in, once.
    @ObservationIgnored var arrived: Set<String> = []
    /// What the ring under the writing box opens.
    var usageShown = false
    /// The agent that takes over with the next message, chosen in the model menu.
    var next: MakerChoice?
    /// The model menu is asked for from elsewhere (⌥⌘M, pictures).
    var choosing = false

    struct Pending: Identifiable, Equatable {
        let id = UUID()
        let text: String
        /// How often it had been said already: "continue" is sent more than once.
        var before = 0
        var date = Date()
        /// Its agent has come to it, also when the chat doesn't show it yet.
        var hasArrived = false
        /// Its agent has been done with something since, and hadn't come to it: it's what it does next, or it's written down in other words.
        var isOverdue = false
        /// Commands, also those for the shell, are written down in another way than they're typed: who knows whether they arrived.
        var canComeBack: Bool { !text.hasPrefix("!") && !AppModel.isCommand(String(text.prefix { !$0.isNewline })) && ProjectReport.read(text) == nil }
        /// Also with what Lanes put around it for an agent that takes over.
        func isIn(_ waiting: [String]) -> Bool { waiting.contains { $0 == text || ChatStore.own($0) == text } }
    }

    /// The writing box, to know which chat has the cursor.
    @ObservationIgnored weak var field: NSTextView?
    var window: NSWindow? { field?.window }
    var hasCursor: Bool { field != nil && field?.window?.firstResponder === field }
    @ObservationIgnored private var transcript: ChatTranscript
    /// A helper's conversation rather than the person's.
    @ObservationIgnored private let ofHelper: Bool
    @ObservationIgnored private var liveStamp: (Int64, Int)?
    /// The last reply that took its place among the entries.
    @ObservationIgnored private var settled: String?
    @ObservationIgnored private var typing: Task<Void, Never>?
    @ObservationIgnored private var quietSince: Date?
    @ObservationIgnored private var file: URL?
    /// Its agent is at it: what was sent meanwhile waits there, however long that takes.
    @ObservationIgnored private var atWork = false
    @ObservationIgnored private var stamp: (Int64, Int)?
    @ObservationIgnored private var seenArtifacts: Set<String> = []

    init(id: UUID, ofHelper: Bool = false) {
        self.id = id
        self.ofHelper = ofHelper
        transcript = ChatTranscript(ofHelper: ofHelper)
    }

    /// Reads the conversation again and again while a view shows it. Between changes that's one
    /// look at the file's date, a few times a second.
    func follow(_ locate: () async -> URL?, shared: () -> SharedPart? = { nil }, live: URL? = nil, working: () -> Bool = { false }, visible: () -> Bool, opensArtifacts: () -> Bool) async {
        followers += 1
        defer { followers -= 1; leftAt = Date() }
        // A reply that was under way before this chat was looked at shows as it is, without being typed out.
        liveStamp = nil
        while !Task.isCancelled {
            atWork = working()
            hasNews = false
            if visible() {
                let part = shared()
                if let part { await part.chat.load() }
                let found = await locate()
                if found != file {
                    file = found
                    stamp = nil
                    transcript = ChatTranscript(ofHelper: ofHelper)
                    claudes = ChatEntries()
                    if found == nil, part == nil { show(claudes, fresh: true, opens: false) }
                }
                // Another agent has it, or had: that comes from Lanes' own file of the chat.
                if part != nil || self.part != nil { await read(part, live: working(), opens: opensArtifacts()) }
                if let live, part == nil || part?.maker == .claude { readLive(live, working: working()) }
                await read(opens: opensArtifacts())
                await findSites()
                await readAgents()
                if file == nil { loaded = true }
            }
            if !visible() { try? await Task.sleep(nanoseconds: 1_500_000_000) } else if let maker = self.part?.maker, maker != .claude {
                // Its program says when there's something new.
                await pause(atLeast: 0.12, atMost: 1.5)
            } else if working() { await pause(atLeast: live != nil || self.part != nil ? 0.12 : 0.35, atMost: 0) } else {
                // Only Claude Code somewhere else can still add to it, or what it says of itself just after its turn.
                await pause(atLeast: 0.35, atMost: Date().timeIntervalSince(changedAt) < 10 ? 0 : 1)
            }
        }
    }

    // MARK: When to look again

    @ObservationIgnored private var hasNews = false
    @ObservationIgnored private var naps: [UUID: Task<Void, Never>] = [:]
    /// When what it shows last changed.
    @ObservationIgnored private var changedAt = Date()

    /// Something is new: looks at once, or as soon as it hasn't just looked.
    func lookAgain() {
        hasNews = true
        changedAt = Date()
        for nap in naps.values { nap.cancel() }
    }

    private func pause(atLeast least: Double, atMost most: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(least * 1_000_000_000))
        guard most > least, !hasNews, !Task.isCancelled else { return }
        let id = UUID(), nap = Task { _ = try? await Task.sleep(nanoseconds: UInt64((most - least) * 1_000_000_000)) }
        naps[id] = nap
        await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
        naps[id] = nil
    }

    // MARK: Conversations several agents had

    /// What Lanes keeps of a conversation, and who has it now.
    struct SharedPart {
        let chat: SharedChat
        let maker: Maker
        /// When it took over: what Claude Code's file has from before is in the chat already.
        let since: Date?
        let session: MakerSession?
    }

    /// The part before Claude's own file, while another agent had a part in the conversation. Its items are here only
    /// while Claude has it: held here too, the whole list would be copied each time it grows.
    @ObservationIgnored private var part: Part?
    private struct Part {
        let chat: UUID, version: Int, maker: Maker, since: Date?
        /// Claude's own file comes after it.
        let isBefore: Bool
        var items: [ChatItem] = []
        func isSame(as other: Part?) -> Bool { other.map { $0.chat == chat && $0.version == version && $0.maker == maker && $0.since == since && $0.isBefore == isBefore } ?? false }
    }
    /// What that part shows while another agent has the conversation, and at which of the chat's versions.
    @ObservationIgnored private var kept: (chat: UUID, version: Int, entries: ChatEntries)?
    /// What `transcript` shows, while Claude's file is all there is.
    @ObservationIgnored private var claudes = ChatEntries()

    private func read(_ now: SharedPart?, live working: Bool, opens: Bool) async {
        guard let now else { (part, kept, stamp) = (nil, nil, nil); return }
        now.chat.onNews = { [weak self] in self?.lookAgain() }
        let was = part, id = now.chat.id, version = now.chat.version
        if now.maker != .claude { write(now.session?.writing, first: was == nil, working: working) }
        if todosNow != now.session?.todos { todosNow = now.session?.todos }
        var next = Part(chat: id, version: version, maker: now.maker, since: now.since, isBefore: now.maker == .claude && file != nil)
        guard !next.isSame(as: was) else { return }
        if next.isBefore { next.items = now.chat.items }
        part = next
        // `read` joins the two.
        guard !next.isBefore else { (kept, stamp) = (nil, nil); return }
        let before = kept?.chat == id ? kept : nil, entries = before?.entries ?? ChatEntries()
        let start = entries.start(changedFrom: before.map { now.chat.firstChange(after: $0.version) } ?? 0), items = Array(now.chat.items[start...])
        let after = await Task.detached(priority: .userInitiated) {
            var after = entries
            after.update(items, from: start)
            return after
        }.value
        guard !Task.isCancelled else { part = nil; return }
        // Another view of it was quicker, and has something newer.
        if let kept, kept.chat == id, kept.version > version { return }
        kept = (id, version, after)
        show(after, fresh: was == nil, opens: opens)
    }
    /// The list another maker's agent keeps, instead of the one in Claude Code's file.
    @ObservationIgnored private var todosNow: [TodoItem]?

    /// Claude's items since it took over, without the handover it was told.
    nonisolated static func part(of items: [ChatItem], since: Date?) -> [ChatItem] {
        items.compactMap { item in
            if let since, item.date.map({ $0 < since }) ?? true { return nil }
            guard case .user(let text, let images) = item.body else { return item }
            let parts = MessageFiles.split(text), words = Handover.words(in: parts.text)
            guard words != parts.text else { return item }
            var item = item
            item.body = .said(MessageFiles.join(words, files: parts.files), images: images)
            return item
        }
    }

    nonisolated private static func whole(_ transcript: ChatTranscript, after before: [ChatItem]?, since: Date?) -> [ChatItem] {
        guard let before else { return part(of: transcript.items, since: nil) }
        let known = Set(before.lazy.map(\.id))
        return before + part(of: transcript.items, since: since).filter { !known.contains($0.id) }
    }

    // MARK: Agents and workflows

    /// How each agent is getting on, by its id, and each workflow, by its task's.
    private(set) var agents: [String: AgentProgress] = [:]
    private(set) var workflows: [String: WorkflowProgress] = [:]
    /// Which agent a call started, while the conversation itself doesn't say yet.
    private(set) var startedAgents: [String: String] = [:]
    /// What Claude Code's own line over its prompt says.
    var line: WorkingLine?
    @ObservationIgnored private var agentReaders: [String: AgentReader] = [:]
    @ObservationIgnored private var workflowReaders: [String: WorkflowReader] = [:]
    /// Finished ones that came into view: they're read once.
    @ObservationIgnored private var wantedAgents: Set<String> = []
    @ObservationIgnored private var wantedWorkflows: Set<String> = []
    /// Ones that ended while they were followed get a last look or two: their files are finished just after.
    @ObservationIgnored private var lastLooks: [String: Int] = [:]
    @ObservationIgnored private var agentsLooked = Date.distantPast

    func want(agent id: String) { if agents[id] == nil { wantedAgents.insert(id); agentsLooked = .distantPast } }
    func want(workflow id: String) { if workflows[id] == nil { wantedWorkflows.insert(id); agentsLooked = .distantPast } }

    /// Looks at the agents at work once a second. Between changes that's one look at each file's size.
    private func readAgents() async {
        guard let file, Date().timeIntervalSince(agentsLooked) > 0.9 else { return }
        agentsLooked = Date()
        let folder = file.deletingPathExtension().appendingPathComponent("subagents").path
        // Calls that wait for their agent: its own record says which one it is.
        let waiting: Set<String> = if case .steps(_, let items)? = entries.last {
            Set(items.compactMap { if case .tool(let call) = $0.body, call.kind == .helper, call.state == .running { call.toolId } else { nil } })
        } else { [] }
        let unknown = waiting.subtracting(startedAgents.keys)
        let running = tasks.filter { $0.state == .running }.suffix(40)
        var agentIds = wantedAgents.union(running.filter { $0.kind == .helper }.map(\.id)).union(waiting.compactMap { startedAgents[$0] })
        func isFinishing(_ task: SideTask) -> Bool {
            guard task.state != .running, task.kind == .workflow ? self.workflowReaders[task.id]?.isOver == false : self.agentReaders[task.id] != nil else { return false }
            let looks = lastLooks[task.id, default: 0]
            return looks < (task.kind == .workflow ? 15 : 2)
        }
        let finishing = tasks.suffix(60).filter { ($0.kind == .workflow || $0.kind == .helper) && isFinishing($0) }
        for task in finishing { lastLooks[task.id, default: 0] += 1 }
        agentIds.formUnion(finishing.filter { $0.kind == .helper }.map(\.id))
        let workflowTasks = tasks.filter { task in
            task.kind == .workflow && task.folder != nil && (task.state == .running || wantedWorkflows.contains(task.id) || finishing.contains { $0.id == task.id })
        }.suffix(12)
        guard !agentIds.isEmpty || !workflowTasks.isEmpty || !unknown.isEmpty else { return }
        let agentReaders = agentReaders, workflowReaders = workflowReaders
        let read = await Task.detached(priority: .utility) { () -> (started: [String: String], agents: [String: AgentReader], workflows: [String: WorkflowReader]) in
            let started = unknown.isEmpty ? [:] : AgentFiles.started(in: folder).filter { unknown.contains($0.key) }
            agentIds.formUnion(started.values)
            var agents: [String: AgentReader] = [:], workflows: [String: WorkflowReader] = [:]
            for id in agentIds {
                var reader = agentReaders[id] ?? AgentReader()
                reader.read(folder + "/agent-\(id).jsonl")
                agents[id] = reader
            }
            for task in workflowTasks {
                var reader = workflowReaders[task.id] ?? WorkflowReader(folder: task.folder ?? "")
                reader.read()
                workflows[task.id] = reader
            }
            return (started, agents, workflows)
        }.value
        guard self.file == file, !Task.isCancelled else { return }
        for (tool, id) in read.started { startedAgents[tool] = id }
        for (id, reader) in read.agents {
            self.agentReaders[id] = reader
            if agents[id] != reader.progress { agents[id] = reader.progress }
        }
        for (id, reader) in read.workflows {
            self.workflowReaders[id] = reader
            if workflows[id] != reader.progress { workflows[id] = reader.progress }
        }
        wantedAgents = []
        wantedWorkflows = []
    }

    /// How many views show it now, and when the last one stopped.
    @ObservationIgnored private var followers = 0
    @ObservationIgnored private var leftAt = Date()

    /// Lets go of what was read from the file, once nobody has looked at it for a while: a long
    /// conversation takes a lot of memory. What's written here, and what's open beside it, stays. It's read again when it's next shown.
    func rest(after quiet: TimeInterval = 600) {
        guard followers == 0, loaded, !readingAll, Date().timeIntervalSince(leftAt) >= quiet else { return }
        settle()
        file = nil
        stamp = nil
        (part, kept) = (nil, nil)
        (transcript, claudes) = (ChatTranscript(ofHelper: ofHelper), ChatEntries())
        entries = []
        changes = []
        tasks = []
        todos = []
        sites = [:]
        (agents, workflows, startedAgents, agentReaders, workflowReaders, lastLooks) = ([:], [:], [:], [:], [:], [:])
        arrived = []
        shown = Self.page
        loaded = false
    }

    /// A very long conversation shows its newest part at once; the rest is read quietly after.
    nonisolated private static let firstLook: UInt64 = 24 << 20
    @ObservationIgnored private var readingAll = false

    private func readAll(_ file: URL) {
        readingAll = true
        let part = part
        Task.detached(priority: .utility) { [weak self, ofHelper] in
            let all = ChatTranscript(ofHelper: ofHelper).updated(from: file)
            var entries = ChatEntries()
            entries.update(Self.whole(all, after: part?.items, since: part?.since), from: 0)
            await self?.gotAll(all, entries, of: file)
        }
    }

    private func gotAll(_ all: ChatTranscript, _ entries: ChatEntries, of file: URL) {
        readingAll = false
        guard self.file == file else { return }
        (transcript, claudes) = (all, part == nil ? entries : ChatEntries())
        // Anything written meanwhile is read on the next look.
        stamp = nil
        show(entries, fresh: true, opens: false)
    }

    private func read(opens: Bool) async {
        guard let file else { return }
        var info = stat()
        guard stat(file.path, &info) == 0 else { return }
        let now = (Int64(info.st_size), info.st_mtimespec.tv_nsec &+ info.st_mtimespec.tv_sec)
        guard stamp == nil || stamp! != now else { return }
        let previous = transcript, before = claudes
        let fresh = previous.offset == 0, part = part
        let (next, entries) = await Task.detached(priority: .userInitiated) {
            let next = previous.updated(from: file, newest: Self.firstLook)
            var entries = part == nil ? before : ChatEntries()
            // Only Claude's file: each of its items is one here.
            let start = part == nil ? entries.start(changedFrom: next.changedFrom) : 0
            entries.update(part == nil ? Self.part(of: Array(next.items[start...]), since: nil) : Self.whole(next, after: part?.items, since: part?.since), from: start)
            return (next, entries)
        }.value
        guard self.file == file, !Task.isCancelled else { return }
        stamp = now
        (transcript, claudes) = (next, part == nil ? entries : ChatEntries())
        if next.isPartial, !readingAll { readAll(file) }
        show(entries, fresh: fresh, opens: opens)
    }

    /// Looks for an address in what new background commands print. Servers say it as they start.
    private func findSites() async {
        guard Date().timeIntervalSince(sitesLooked) > 1.2 else { return }
        sitesLooked = Date()
        let open = tasks.filter { $0.kind == .command && $0.state == .running && sites[$0.id] == nil }.suffix(6).compactMap { task in task.output.map { (task.id, $0) } }
        guard !open.isEmpty else { return }
        let found = await Task.detached { () -> [(String, URL)] in
            open.compactMap { id, path in
                guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
                defer { try? handle.close() }
                guard let data = try? handle.read(upToCount: 40_000), let url = LocalSite.first(in: String(decoding: data, as: UTF8.self)) else { return nil }
                return (id, url)
            }
        }.value
        for (id, url) in found { sites[id] = url }
    }

    // MARK: The reply being written

    private func readLive(_ file: URL, working: Bool) {
        // Stopped part-way, or never saved: it doesn't stay behind.
        if live != nil, !working {
            if let quietSince, Date().timeIntervalSince(quietSince) > 2.5 { settle(); return }
            quietSince = quietSince ?? Date()
        } else { quietSince = nil }
        var info = stat()
        guard stat(file.path, &info) == 0 else { return }
        let now = (Int64(info.st_size), info.st_mtimespec.tv_nsec &+ info.st_mtimespec.tv_sec), first = liveStamp == nil
        guard liveStamp == nil || liveStamp! != now else { return }
        liveStamp = now
        write((try? Data(contentsOf: file)).flatMap(LiveText.read), first: first, working: working)
    }

    /// The reply under way, as far as it's written.
    private func write(_ next: LiveText?, first: Bool, working: Bool) {
        guard let next, !next.text.isEmpty, next.id != settled else {
            // Another maker's program says nothing more of a reply it gave up.
            if part != nil, live != nil, held == nil, !working { settle() }
            return
        }
        // Not Claude's last word any more, only the last thing in the file.
        if first, !working || isSaved(next) { settled = next.id; return }
        if live?.id != next.id {
            if live != nil { settle() }
            typed = first || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? next.text.count : 0
        }
        if held == nil { live = next }
        type()
    }

    private func isSaved(_ text: LiveText) -> Bool {
        entries.suffix(8).contains { if case .message(let item) = $0, case .text(let saved) = item.body { return text.isSame(as: saved) } else { return false } }
    }

    /// Lets the words out at a steady pace: Claude Code hands them over a paragraph at a time.
    private func type() {
        guard typing == nil else { return }
        typing = Task { [weak self] in
            var rest = LiveText.tick
            while let self, let live, typed < liveLength, !Task.isCancelled {
                typed = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? liveLength : typed + LiveText.pace(behind: liveLength - typed, isFinal: live.isFinal, after: rest)
                // What the main thread does meanwhile is mostly drawing them.
                let before = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                try? await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000))
                rest = LiveText.rest(after: Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - before) / 1_000_000_000, isSaving: ProcessInfo.processInfo.isLowPowerModeEnabled)
            }
            guard let self, !Task.isCancelled else { return }
            typing = nil
            if held != nil { settle() }
        }
    }

    /// The saved reply takes its place.
    private func settle() {
        settled = live?.id ?? settled
        if let held { arrived.remove(held) }
        typing?.cancel()
        typing = nil
        live = nil
        held = nil
        quietSince = nil
    }

    /// The reply arrived in the conversation's file: it waits there until its words are out,
    /// unless Claude has already gone on to something else.
    private func hold(among new: [ChatEntry]) {
        guard let live else { return }
        let last = new.suffix(6).reversed().first { if case .message(let item) = $0, case .text(let saved) = item.body { return live.isSame(as: saved) } else { return false } }
        guard case .message(let item)? = last, case .text(let saved) = item.body else { return }
        if new.last?.id == item.id, typed < saved.count, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            held = item.id
            self.live = LiveText(id: live.id, text: saved, isFinal: true)
            type()
        } else {
            arrived.remove(item.id)
            settle()
        }
    }

    /// The words out so far.
    var liveWords: String? { live.map { LiveText.upTo(typed, of: $0.text) } }

    /// The entries to show: a reply still being typed out isn't there twice.
    var shownEntries: ArraySlice<ChatEntry> {
        let recent = entries.suffix(shown)
        return held != nil && recent.last?.id == held ? recent.dropLast() : recent
    }

    /// A helper's conversation is saved beside this one.
    func helperFile(_ id: String) -> String? {
        file.map { $0.deletingPathExtension().appendingPathComponent("subagents/agent-\(id).jsonl").path }
    }

    private func show(_ made: ChatEntries, fresh: Bool, opens: Bool) {
        let new = made.all
        // Those are the ones that show already.
        let same = !fresh && made.unchanged <= entries.count ? made.unchanged : 0
        if loaded, !fresh, new.count > entries.count, new.count - entries.count < 12 { arrived.formUnion(new.suffix(new.count - entries.count).map(\.id)) }
        hold(among: new)
        changedAt = Date()
        if tasks != transcript.tasks { tasks = transcript.tasks }
        let list = todosNow ?? transcript.todos
        if todos != list { todos = list }
        if entries.count != new.count || entries[same...] != new[same...] { entries = new; wentBackTo = nil }
        if changes != made.changes { changes = made.changes }
        // A sent message is in the file now: its place is taken by the real one.
        if !pending.isEmpty {
            // One that's still waiting to go stays, however long that takes.
            let said = Self.said(new), waiting = self.waiting
            pending.removeAll { (said[Self.key($0.text)] ?? 0) > $0.before || (!atWork && Date().timeIntervalSince($0.date) > 90 && !$0.isIn(waiting)) }
        }
        // Something new to look at, made while the person watches: open it, as Claude's app does.
        let cards = new[same...].compactMap { entry -> (String, ArtifactLink)? in if case .artifact(let id, let link) = entry { return (id, link) } else { return nil } }
        if let newest = cards.last, !seenArtifacts.contains(newest.0), newest.1.path != nil, loaded, !fresh, opens, panel == nil { panel = .file(newest.1) }
        seenArtifacts.formUnion(cards.map(\.0))
        loaded = true
    }

    /// A command goes by its name alone: Claude Code doesn't always write down the words after it. It never gets invisible
    /// characters, so they don't count.
    static func key(_ text: String) -> String {
        let text = PromptText.typed(text)
        let name = text.range(of: #"^/[A-Za-z][\w:.-]*(?= [^\n\t]*$)"#, options: .regularExpression)
        return String((name.map { text[$0] } ?? text[...]).filter { !$0.isWhitespace }.prefix(200))
    }

    private func keepOpen(_ content: PanelContent, afresh: Bool) {
        if afresh { opened = hasOverview && content != .overview ? [.overview, content] : [content] } else if let known = opened.firstIndex(where: { $0.id == content.id }) { opened[known] = content } else { opened.append(content) }
        if opened.count > 8 { opened.remove(at: opened.first == .overview ? 1 : 0) }
    }

    /// What shows now: over a narrow chat, the Overview only when it's asked for.
    var shownPanel: PanelContent? { panel == .overview && !roomBeside && !overviewOver ? nil : panel }
    var showsOverview: Bool { hasOverview && shownPanel != nil }

    /// Closes the panel. A narrow project goes back to its conversation, and its Overview stays where it was.
    func closePanel() {
        if hasOverview, !roomBeside { panel = .overview; overviewOver = false } else { panel = nil }
        if hasOverview, roomBeside { UserDefaults.standard.set(true, forKey: Self.closedKey) }
    }

    func showOverview() {
        hasOverview = true
        panel = .overview
        overviewOver = !roomBeside
        UserDefaults.standard.removeObject(forKey: Self.closedKey)
    }

    func toggleOverview() { if showsOverview { closePanel() } else { showOverview() } }

    /// A project's conversation comes with its Overview, unless it was closed the last time.
    func becomeProjects() {
        guard !hasOverview else { return }
        hasOverview = true
        if panel == nil, !UserDefaults.standard.bool(forKey: Self.closedKey) { panel = .overview }
    }
    private static let closedKey = "overviewClosed"

    /// Closes one of the panel's tabs; the last one closes the panel.
    func closeTab(_ content: PanelContent) {
        guard let index = opened.firstIndex(where: { $0.id == content.id }), opened.count > 1 else { panel = nil; return }
        opened.remove(at: index)
        if panel?.id == content.id { panel = opened[min(index, opened.count - 1)] }
    }

    /// Brings up Claude Code's own screen for a command.
    func open(screen command: String, about: String? = nil) {
        terminalShown = true
        screen = Screen(command: command.split(separator: " ").first.map(String.init) ?? command, about: about)
    }

    /// Every message that hasn't gone yet, in order.
    private var waiting: [String] { settling + (inPrompt.map { [$0.text] } ?? []) + (going.map { [$0] } ?? []) + outbox + passing.map(\.text) }

    var hasWaiting: Bool { !waiting.isEmpty }
    func isWaiting(_ message: Pending) -> Bool { message.isIn(waiting) }

    /// A message without what Lanes put around it for an agent that takes over: that isn't the person's to read or change.
    nonisolated static func own(_ text: String) -> String {
        let parts = MessageFiles.split(text)
        return MessageFiles.join(LeadWords.words(in: Handover.words(in: parts.text)), files: parts.files)
    }

    /// What a quit would lose: words waiting to go are written and not sent, like what's in the box.
    private func written() {
        guard let onWriting else { return }
        let waiting = waiting, words = waiting.map(Self.own).filter { !AppModel.isCommand($0) && ProjectReport.read($0) == nil }
        onWriting(Draft(text: (words + (draft.isEmpty ? [] : [draft])).joined(separator: "\n\n"), files: files.map(\.path), comments: comments),
                  pending.filter { $0.canComeBack && !$0.hasArrived && !$0.isIn(waiting) }.map { .init(text: $0.text, date: $0.date) })
    }

    /// Takes a message that's still waiting off the list. False when it isn't there any more.
    @discardableResult
    func drop(_ message: Pending) -> Bool {
        guard let index = pending.firstIndex(where: { $0.id == message.id }) else { return false }
        pending.remove(at: index)
        return true
    }

    func dropCommand(_ command: String) { pending.removeAll { $0.isIn([command]) } }

    /// Sent, and as far as anyone has seen its agent hasn't come to them yet.
    var onTheWay: [Pending] {
        let waiting = waiting
        return pending.filter { !$0.hasArrived && !$0.isIn(waiting) }
    }

    /// Its agent has this one.
    func arrived(_ text: String) { arrived(only: Set(onTheWay.filter { $0.isIn([text]) }.map(\.id))) }
    func arrived(only these: Set<UUID>) { for index in pending.indices where these.contains(pending[index].id) && !pending[index].hasArrived { pending[index].hasArrived = true } }
    func overdue(_ these: Set<UUID>) { for index in pending.indices where these.contains(pending[index].id) && !pending[index].isOverdue { pending[index].isOverdue = true } }

    func sent(_ text: String) { pending.append(Pending(text: text, before: count(of: Self.key(text)))) }

    /// Puts words that couldn't be sent back in the writing box, before anything written since.
    func takeBack(_ text: String) {
        pending.removeAll { $0.isIn([text]) }
        let words = Self.own(text)
        // News for the agent isn't the person's either.
        guard ProjectReport.read(words) == nil else { onNewsBack?(); return }
        draft = draft.isEmpty ? words : words + "\n\n" + draft
    }

    /// Nobody takes over after all: the words go back in the box.
    func takeBackPassing() {
        let words = passing
        passing = []
        for one in words.reversed() { takeBack(one.text) }
    }

    func takeBackAll() {
        guard !outbox.isEmpty else { return }
        let words = outbox
        outbox = []
        for text in words.reversed() { takeBack(text) }
    }

    /// How many of the latest messages say this.
    private func count(of key: String) -> Int { Self.said(entries)[key] ?? 0 }

    private static func said(_ entries: [ChatEntry]) -> [String: Int] {
        entries.reduce(into: [:]) { counts, entry in
            guard case .message(let item) = entry else { return }
            switch item.body {
            case .user(let text, _): counts[key(text), default: 0] += 1
            case .command(let name, _): counts[key(name), default: 0] += 1
            default: break
            }
        }
    }

    var isEmpty: Bool { entries.isEmpty && pending.isEmpty }
}
