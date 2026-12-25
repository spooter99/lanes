import AppKit
import Observation
import LanesCore

/// What the panel beside the chat shows.
enum PanelContent: Equatable {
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
    private(set) var pending: [Pending] = []
    /// Messages waiting for Claude Code to be ready (it's starting, or asking something first).
    var outbox: [String] = [] { didSet { written() } }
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
    /// Called with whatever is written and not sent, each time it changes.
    @ObservationIgnored var onWriting: ((Draft) -> Void)?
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
    private(set) var live: LiveText?
    private(set) var typed = 0
    /// That reply's place in the conversation's file: it takes over once the words have caught up.
    private(set) var held: String?
    /// Entries that came while the person watched: they fade in, once.
    @ObservationIgnored var arrived: Set<String> = []
    /// What the ring under the writing box opens.
    var usageShown = false

    struct Pending: Identifiable, Equatable {
        let id = UUID()
        let text: String
        /// How often it had been said already: "continue" is sent more than once.
        var before = 0
        let date = Date()
        func isIn(_ waiting: [String]) -> Bool { waiting.contains(text) }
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
    @ObservationIgnored private var stamp: (Int64, Int)?
    @ObservationIgnored private var seenArtifacts: Set<String> = []

    init(id: UUID, ofHelper: Bool = false) {
        self.id = id
        self.ofHelper = ofHelper
        transcript = ChatTranscript(ofHelper: ofHelper)
    }

    /// Reads the conversation again and again while a view shows it. Between changes that's one
    /// look at the file's date, a few times a second.
    func follow(_ locate: () async -> URL?, live: URL? = nil, working: () -> Bool = { false }, visible: () -> Bool, opensArtifacts: () -> Bool) async {
        followers += 1
        defer { followers -= 1; leftAt = Date() }
        // A reply that was under way before this chat was looked at shows as it is, without being typed out.
        liveStamp = nil
        while !Task.isCancelled {
            if visible() {
                let found = await locate()
                if found != file {
                    file = found
                    stamp = nil
                    transcript = ChatTranscript(ofHelper: ofHelper)
                    if found == nil { show([], [], fresh: true, opens: false) }
                }
                if let live { readLive(live, working: working()) }
                await read(opens: opensArtifacts())
                await findSites()
                await readAgents()
                if file == nil { loaded = true }
            }
            try? await Task.sleep(nanoseconds: !visible() ? 1_500_000_000 : live != nil && working() ? 120_000_000 : 350_000_000)
        }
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
        transcript = ChatTranscript(ofHelper: ofHelper)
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
        Task.detached(priority: .utility) { [weak self, ofHelper] in
            let all = ChatTranscript(ofHelper: ofHelper).updated(from: file)
            let entries = ChatEntry.entries(all.items), changes = all.items.changedFiles
            await self?.gotAll(all, entries, changes, of: file)
        }
    }

    private func gotAll(_ all: ChatTranscript, _ entries: [ChatEntry], _ changes: [FileChange], of file: URL) {
        readingAll = false
        guard self.file == file else { return }
        transcript = all
        // Anything written meanwhile is read on the next look.
        stamp = nil
        show(entries, changes, fresh: true, opens: false)
    }

    private func read(opens: Bool) async {
        guard let file else { return }
        var info = stat()
        guard stat(file.path, &info) == 0 else { return }
        let now = (Int64(info.st_size), info.st_mtimespec.tv_nsec &+ info.st_mtimespec.tv_sec)
        guard stamp == nil || stamp! != now else { return }
        let previous = transcript
        let fresh = previous.offset == 0
        let (next, entries, changes) = await Task.detached(priority: .userInitiated) {
            let next = previous.updated(from: file, newest: Self.firstLook)
            return (next, ChatEntry.entries(next.items), next.items.changedFiles)
        }.value
        guard self.file == file, !Task.isCancelled else { return }
        stamp = now
        transcript = next
        if next.isPartial, !readingAll { readAll(file) }
        show(entries, changes, fresh: fresh, opens: opens)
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
        guard let data = try? Data(contentsOf: file), let next = LiveText.read(data), !next.text.isEmpty, next.id != settled else { return }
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
            while let self, let live, typed < live.text.count, !Task.isCancelled {
                typed = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? live.text.count : typed + LiveText.pace(behind: live.text.count - typed, isFinal: live.isFinal)
                try? await Task.sleep(nanoseconds: 60_000_000)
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

    private func show(_ new: [ChatEntry], _ newChanges: [FileChange], fresh: Bool, opens: Bool) {
        if loaded, !fresh, new.count > entries.count, new.count - entries.count < 12 { arrived.formUnion(new.suffix(new.count - entries.count).map(\.id)) }
        hold(among: new)
        if tasks != transcript.tasks { tasks = transcript.tasks }
        if todos != transcript.todos { todos = transcript.todos }
        if entries != new { entries = new; wentBackTo = nil }
        if changes != newChanges { changes = newChanges }
        // A sent message is in the file now: its place is taken by the real one.
        if !pending.isEmpty {
            // One that's still waiting to go stays, however long that takes.
            let said = Self.said(new), waiting = outbox + (inPrompt.map { [$0.text] } ?? [])
            pending.removeAll { (said[Self.key($0.text)] ?? 0) > $0.before || (Date().timeIntervalSince($0.date) > 90 && !$0.isIn(waiting)) }
        }
        // Something new to look at, made while the person watches: open it, as Claude's app does.
        let cards = new.compactMap { entry -> (String, ArtifactLink)? in if case .artifact(let id, let link) = entry { return (id, link) } else { return nil } }
        if let newest = cards.last, !seenArtifacts.contains(newest.0), newest.1.path != nil, loaded, !fresh, opens, panel == nil { panel = .file(newest.1) }
        seenArtifacts.formUnion(cards.map(\.0))
        loaded = true
    }

    /// A command goes by its name alone: Claude Code doesn't always write down the words after it.
    private static func key(_ text: String) -> String {
        let name = text.range(of: #"^/[A-Za-z][\w:.-]*(?= [^\n\t]*$)"#, options: .regularExpression)
        return String((name.map { text[$0] } ?? text[...]).filter { !$0.isWhitespace }.prefix(200))
    }

    private func keepOpen(_ content: PanelContent, afresh: Bool) {
        if afresh { opened = [content] } else if let known = opened.firstIndex(where: { $0.id == content.id }) { opened[known] = content } else { opened.append(content) }
        if opened.count > 8 { opened.removeFirst() }
    }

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

    /// What a quit would lose: words waiting to go are written and not sent, like what's in the box.
    private func written() {
        guard let onWriting else { return }
        let waiting = ((inPrompt.map { [$0.text] } ?? []) + outbox).filter { !AppModel.isCommand($0) }
        onWriting(Draft(text: (waiting + (draft.isEmpty ? [] : [draft])).joined(separator: "\n\n"), files: files.map(\.path), comments: comments))
    }

    /// Takes a message that's still waiting off the list. False when it isn't there any more.
    @discardableResult
    func drop(_ message: Pending) -> Bool {
        guard let index = pending.firstIndex(where: { $0.id == message.id }) else { return false }
        pending.remove(at: index)
        return true
    }

    func dropCommand(_ command: String) { pending.removeAll { $0.isIn([command]) } }

    func sent(_ text: String) { pending.append(Pending(text: text, before: count(of: Self.key(text)))) }

    /// Puts words that couldn't be sent back in the writing box, before anything written since.
    func takeBack(_ text: String) { draft = draft.isEmpty ? text : text + "\n\n" + draft }

    func takeBackAll() {
        guard !outbox.isEmpty else { return }
        let words = outbox
        outbox = []
        pending.removeAll { $0.isIn(words) }
        takeBack(words.joined(separator: "\n\n"))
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
