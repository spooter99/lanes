import Foundation

/// Something a chat made to be looked at: a page, a document, a picture, or a page it published.
public struct MadeThing: Equatable, Identifiable, Sendable {
    public var link: ArtifactLink
    /// When it was last written or published there.
    public var date: Date?
    /// The same file or page, whoever made it again.
    public var id: String { link.path ?? link.url?.absoluteString ?? link.title }
    public var title: String { link.title }

    public init(link: ArtifactLink, date: Date? = nil) { (self.link, self.date) = (link, date) }

    /// The newest first, each file or page once. One that was published too goes by the title it got there.
    public static func all(in items: [ChatItem]) -> [MadeThing] {
        var out: [MadeThing] = []
        func add(_ link: ArtifactLink, _ date: Date?) {
            guard let same = out.firstIndex(where: { ($0.link.path != nil && $0.link.path == link.path) || ($0.link.url != nil && $0.link.url == link.url) }) else { out.append(MadeThing(link: link, date: date)); return }
            // Newer ones came first.
            if out[same].link.url == nil, let url = link.url { (out[same].link.url, out[same].link.title) = (url, link.title) }
            if out[same].link.path == nil { out[same].link.path = link.path }
        }
        for item in items.reversed() {
            guard case .tool(let call) = item.body, call.state == .done else { continue }
            if let link = call.artifact { add(link, item.date) } else if call.kind == .sent {
                for file in call.files.reversed() where ArtifactLink.isPreviewable(file.path) { add(ArtifactLink(title: (file.path as NSString).lastPathComponent, path: file.path), item.date) }
            } else if call.kind == .write, let path = call.path, ArtifactLink.isPreviewable(path), !ArtifactLink.isMemory(path) {
                add(ArtifactLink(title: (path as NSString).lastPathComponent, path: path), item.date)
            } else if let path = LeadTools.addedFile(call), ArtifactLink.isPreviewable(path) {
                add(ArtifactLink(title: (path as NSString).lastPathComponent, path: path), item.date)
            }
        }
        return out
    }
}

/// Which of the things a project's chats made the person has opened (`opened.json` in its folder).
public struct OpenedThings: Codable, Equatable, Sendable {
    private var opened: [String: Date] = [:]
    /// Older than this it's no news, opened or not.
    public static let newFor: TimeInterval = 7 * 24 * 3600
    static let most = 400

    public init() {}

    /// Not opened since it was last made.
    public func isNew(_ id: String, made: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(made) < Self.newFor && (opened[id].map { $0 < made } ?? true)
    }

    public mutating func open(_ id: String, now: Date = Date()) {
        opened[id] = now
        if opened.count > Self.most { opened = Dictionary(uniqueKeysWithValues: opened.sorted { $0.value > $1.value }.prefix(Self.most * 3 / 4).map { ($0.key, $0.value) }) }
    }

    public static func load(_ file: URL) -> OpenedThings {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? Data(contentsOf: file)).flatMap { try? decoder.decode(OpenedThings.self, from: $0) } ?? OpenedThings()
    }

    public func save(_ file: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try PrivateFile.write(try encoder.encode(self), to: file)
    }
}

extension ProjectPlace {
    /// What the person has opened of what its chats made.
    public var opened: URL { folder.appendingPathComponent("opened.json") }
}

/// What an agent's last message asks of the person, when that's how it ends: "Say go to start the second run."
public enum LastWords {
    public static func ask(_ text: String) -> String? {
        var inCode = false
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { line in
            if line.hasPrefix("```") { inCode.toggle(); return false }
            return !inCode && !line.isEmpty && !line.hasPrefix("|") && line.contains { $0.isLetter }
        }
        // A question can have its answers listed under it.
        for line in lines.suffix(8).reversed() {
            if let asked = asked(in: line) { return asked }
            guard isListed(line) else { return nil }
        }
        return nil
    }

    private static func isListed(_ line: String) -> Bool { line.range(of: #"^([-*+•]|\d+[.)]|[A-Za-z][.)])\s"#, options: .regularExpression) != nil }

    /// How a sentence begins that wants something of the person.
    private static let begins = ["say go", "say when", "say which", "say yes", "say so", "say if", "say the word", "say what", "tell me", "let me know which", "let me know when", "let me know what", "let me know how", "let me know whether",
                                 "reply with", "answer with", "answer the", "pick one", "pick a ", "pick the", "pick which", "choose one", "choose a ", "choose the", "choose which", "choose between", "send me", "give me the", "i need you", "i need your",
                                 "waiting for you", "waiting on you", "i'm waiting for", "please confirm", "confirm that", "confirm the", "approve the"]
    /// Politeness, not a question.
    private static let polite = ["anything else", "any questions", "any other questions", "something else", "make sense?", "sound good?"]

    private static func asked(in line: String) -> String? {
        guard let plain = ChatGlance.line(line) else { return nil }
        for sentence in sentences(plain).reversed() {
            let low = sentence.lowercased()
            guard !polite.contains(where: low.contains) else { continue }
            if sentence.hasSuffix("?") || sentence.hasSuffix("؟") || begins.contains(where: low.hasPrefix) { return String(sentence.prefix(200)) }
        }
        return nil
    }

    private static func sentences(_ text: String) -> [String] {
        text.replacingOccurrences(of: #"([.!?؟…])\s+"#, with: "$1\n", options: .regularExpression).split(separator: "\n").map(String.init)
    }
}

/// How long ago, in as few letters as a list has room for: "now", "5m", "16h", "3d".
public enum ShortAge {
    public static func words(_ date: Date, now: Date = Date()) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        return switch seconds {
        case ..<60: "now"
        case ..<3600: "\(seconds / 60)m"
        case ..<86_400: "\(seconds / 3600)h"
        case ..<(86_400 * 14): "\(seconds / 86_400)d"
        case ..<(86_400 * 7 * 9): "\(seconds / 86_400 / 7)w"
        case ..<(86_400 * 365): "\(seconds / 86_400 / 30)mo"
        default: "\(seconds / 86_400 / 365)y"
        }
    }
}
