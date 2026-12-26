import Darwin
import Foundation

/// A conversation a maker's program has saved on this Mac, whoever began it: Lanes, the program in a
/// terminal, or the maker's own app.
public struct MakerConversation: Equatable, Identifiable, Sendable {
    /// The program's own id for it.
    public var id: String
    public var title: String
    public var folder: String
    public var lastActive: Date

    public init(id: String, title: String, folder: String, lastActive: Date) {
        (self.id, self.title, self.folder, self.lastActive) = (id, title, folder, lastActive)
    }

    /// What a list calls it: the program's name for it, else the first thing said.
    static func title(_ name: String?, said: String? = nil, folder: String) -> String {
        for text in [name, said.map(PastWords.of)] {
            guard let line = text?.split(whereSeparator: \.isNewline).first.map({ $0.trimmingCharacters(in: .whitespaces) }), !line.isEmpty, !line.hasPrefix("<") else { continue }
            return String(ChatDigest.oneLine(line, 120))
        }
        return (folder as NSString).lastPathComponent
    }
}

/// What was said in one of them, read without opening it to work in.
public struct MakerPast: Equatable, Sendable {
    public enum Trouble: Equatable, Sendable {
        /// Its program doesn't have it any more.
        case gone
        case failed(String)
    }

    public var items: [ChatItem]
    /// There's more before these.
    public var isCut: Bool
    /// Another program has it open right now. nil when there's no telling.
    public var isOpenElsewhere: Bool?
    public var trouble: Trouble?

    public init(items: [ChatItem] = [], isCut: Bool = false, isOpenElsewhere: Bool? = nil, trouble: Trouble? = nil) {
        (self.items, self.isCut, self.isOpenElsewhere, self.trouble) = (items, isCut, isOpenElsewhere, trouble)
    }

    /// The most that's kept of what one step printed.
    static let mostOutput = 60_000

    /// The most that's kept of all of it: Lanes has it in memory while it shows, and a copy on the disk.
    static let mostKept = 48 << 20

    /// The latest part of one that's longer than that.
    mutating func shorten(to most: Int = mostKept) {
        var room = most, first = items.count
        while first > 0 {
            room -= Self.weight(items[first - 1])
            guard room >= 0 || first == items.count else { break }
            first -= 1
        }
        guard first > 0 else { return }
        items.removeFirst(first)
        isCut = true
    }

    private static func weight(_ item: ChatItem) -> Int {
        switch item.body {
        case .user(let text, let images): 200 + text.utf8.count + images.reduce(0) { $0 + $1.count }
        case .text(let text): 200 + text.utf8.count
        case .tool(let call): 400 + call.output.utf8.count + call.detail.utf8.count + (call.picture?.count ?? 0) + (call.change?.lines.reduce(0) { $0 + $1.text.utf8.count + 40 } ?? 0)
        default: 200
        }
    }

    /// Ready for the chat: the person's own words, a time for each, and nothing that's endless.
    static func tidy(_ items: [ChatItem], of maker: Maker, at date: Date) -> [ChatItem] {
        items.compactMap { item in
            var item = item
            item.maker = maker
            item.date = item.date ?? date
            switch item.body {
            case .user(let text, let images):
                let words = PastWords.of(text)
                if words.isEmpty, images.isEmpty { return nil }
                item.body = .user(text: words, images: images)
            case .tool(var call):
                if call.state == .running { call.state = .done }
                if call.output.utf8.count > mostOutput { call.output = call.output.prefix(mostOutput / 4) + "\n…\n" + call.output.suffix(mostOutput / 2) }
                item.body = .tool(call)
            default: break
            }
            return item
        }
    }
}

/// The person's words in a message a program sent for them.
enum PastWords {
    /// Codex's editor extension puts what's open in the editor before what the person wrote.
    private static let editorMark = "## My request for Codex:"

    static func of(_ text: String) -> String {
        let words = Handover.words(in: text)
        guard words.hasPrefix("# Context from my IDE setup:"), let mark = words.range(of: editorMark) else { return words }
        return words[mark.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension MakerEngine {
    public func earlier(_ program: MakerProgram) async -> [MakerConversation]? { [] }
    public func past(_ conversation: MakerConversation, _ program: MakerProgram) async -> MakerPast {
        MakerPast(trouble: .failed("Lanes can't read \(program.maker.name)'s earlier conversations."))
    }
}

/// Which programs have a file open, as macOS says of the person's own ones. Nothing in the file is read.
enum OpenFile {
    /// Whether a maker's program has it open, other than those `mine` started. Only programs of that name are looked
    /// at: a backup or Spotlight may look into the file too, and asking about every program takes seconds.
    static func isOpen(_ path: String, by command: String, besides mine: Int32 = getpid()) -> Bool {
        var info = stat()
        guard stat(path, &info) == 0 else { return false }
        return programs(named: command).contains { !comes($0, from: mine) && holds($0, info) }
    }

    /// Said as a conversation goes on here that another of its programs has open: both can write to it, and neither hears of the other.
    static func warning(_ maker: Maker, _ files: [String]) -> [MakerEvent] {
        guard files.contains(where: { isOpen($0, by: maker.command) }) else { return [] }
        return [.notice("\(maker.name) has this conversation open somewhere else too, like Terminal or its own app. What's said there doesn't show here, so close it there before you go on.")]
    }

    private static func programs(named command: String) -> [Int32] {
        var pids = [Int32](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        return pids.prefix(Int(max(0, count))).filter { $0 > 0 && (ForegroundProgram.executablePath($0) as NSString?)?.lastPathComponent.lowercased().contains(command) == true }
    }

    private static func holds(_ pid: Int32, _ file: stat) -> Bool {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return false }
        var open = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride + 16)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &open, Int32(open.count * MemoryLayout<proc_fdinfo>.stride))
        return open.prefix(Int(max(0, used)) / MemoryLayout<proc_fdinfo>.stride).contains { one in
            guard one.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return false }
            var node = vnode_fdinfo()
            guard proc_pidfdinfo(pid, one.proc_fd, PROC_PIDFDVNODEINFO, &node, Int32(MemoryLayout<vnode_fdinfo>.size)) > 0 else { return false }
            return node.pvi.vi_stat.vst_ino == file.st_ino && node.pvi.vi_stat.vst_dev == UInt32(bitPattern: file.st_dev)
        }
    }

    private static func comes(_ pid: Int32, from ancestor: Int32) -> Bool {
        var pid = pid
        for _ in 0..<12 where pid > 1 {
            if pid == ancestor { return true }
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return false }
            pid = Int32(info.pbi_ppid)
        }
        return false
    }
}
