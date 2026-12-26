import Foundation

/// Whether an agent's tests passed, as far as its steps show it.
public enum TestRun: Equatable, Sendable {
    /// With how many, when it was printed.
    case passed(Int?), failed(Int?)
    /// They ran, and what was printed doesn't say how it went.
    case ran

    public var words: String {
        switch self {
        case .passed(let n): n.map { $0 == 1 ? "1 test passed" : "\($0) tests passed" } ?? "Tests passed"
        case .failed(let n): n.map { $0 == 1 ? "1 test failed" : "\($0) tests failed" } ?? "Tests failed"
        case .ran: "Ran the tests"
        }
    }

    /// What tests are run with, where a command begins: not in a file's name or a search.
    private static let runners: NSRegularExpression = {
        let begins = #"(?:^|[;&|(]\s*|/|-l?c\s+['"]|^(?:[A-Z_]+=\S+\s+)+|\b(?:time|env|exec|npx|bunx|yarn|(?:poetry|uv|bundle|pnpm)\s+(?:run|exec))\s+)"#
        let tools = [#"(?:npm|pnpm|yarn|bun|deno)(?:\s+run)?\s+(?:-\S+\s+)*(?:test|t)"#, "jest", "vitest", "mocha", "ava", #"playwright\s+test"#, #"cypress\s+run"#, #"node\s+--test"#, "pytest", #"python3?\s+-m\s+(?:pytest|unittest)"#, "tox",
                     #"(?:go|cargo|swift|dotnet|mix|flutter|dart|zig\s+build|bazel)\s+(?:[-+]\S+\s+)*test"#, #"cargo\s+nextest\s+run"#, #"xcodebuild\s[^;&|]*\btest"#, #"make\s+(?:\S+\s+)*(?:test|check)"#, "ctest", "rspec", #"(?:rails|rake)\s+test"#, "phpunit",
                     #"php\s+artisan\s+test"#, #"(?:gradlew?|mvnw?)\s[^;&|]*\b:?test\w*"#]
        return try! NSRegularExpression(pattern: begins + "(?:" + tools.joined(separator: "|") + #")(?::\S+)?(?=$|[\s;&|)'"])"#, options: [.caseInsensitive])
    }()

    /// nil when the step isn't a run of tests, or isn't over.
    public static func read(_ call: ToolCall) -> TestRun? {
        guard call.kind == .command, call.state != .running else { return nil }
        let command = String((call.detail.isEmpty ? call.title : call.detail).prefix(2_000))
        guard runners.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)) != nil else { return nil }
        let said = Self.count(in: call.output)
        if let failed = said.failed, failed > 0 { return .failed(failed) }
        if call.state == .failed { return .failed(nil) }
        if let passed = said.passed { return .passed(passed) }
        // Without a word on it, a pipe's own end says nothing about what came before it.
        return command.contains("|") ? .ran : .passed(nil)
    }

    /// "12 passed", "Tests: 2 failed, 10 passed, 12 total", "Executed 41 tests, with 0 failures": the last of each that was printed.
    private static func count(in output: String) -> (passed: Int?, failed: Int?) {
        let text = String(output.suffix(6_000)).replacingOccurrences(of: "\u{1b}\\[[0-9;]*m", with: "", options: .regularExpression)
        func last(_ patterns: [String]) -> Int? {
            for pattern in patterns {
                guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines]),
                      let match = expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).last, let range = Range(match.range(at: 1), in: text) else { continue }
                return Int(text[range])
            }
            return nil
        }
        // A runner counts its files too ("Test Files  3 passed"): the line about the tests comes first.
        return (last([#"^\s*Tests:?\s.*?(\d+) pass(?:ed|ing)?\b"#, #"(?<!Files )(?<!Files  )(\d+) (?:tests? |examples? )?pass(?:ed|ing)?\b"#, #"^# pass (\d+)"#, #"Executed (\d+) tests?, with 0 failures"#, #"Test run with (\d+) tests? .*passed"#, #"(\d+) examples?, 0 failures"#]),
                last([#"^\s*Tests:?\s.*?(\d+) fail(?:ed|ing|ures?)?\b"#, #"(\d+) (?:tests? |examples? )?fail(?:ed|ing|ures?)\b"#, #"^# fail (\d+)"#, #"failures=(\d+)"#]))
    }
}

/// What came of a task in one conversation: its answer, how its last turn ended, and what its steps show.
public struct TogetherAnswer: Equatable, Sendable {
    /// Its last words, in Markdown.
    public var words = ""
    /// nil while it's in the middle of something, or was cut off there.
    public var end: TogetherRun.End?
    /// The last time its tests ran.
    public var tests: TestRun?
    /// The files its own steps changed, for one that has no copy to look at.
    public var changes: [FileChange] = []

    public init() {}

    public static func read(_ items: [ChatItem]) -> TogetherAnswer {
        var answer = TogetherAnswer()
        let last = items.lastIndex { if case .user = $0.body { return true } else { return false } }.map { items[($0 + 1)...] } ?? items[...]
        for item in last {
            switch item.body {
            case .text(let text): (answer.words, answer.end) = (text, .answered)
            case .note(.error(let words)): answer.end = .failed(words)
            case .note(.interrupted): answer.end = .interrupted
            case .tool(let call) where !call.isQuiet: answer.end = nil
            case .tool, .thinking, .command, .note, .user: continue
            }
        }
        // Tests it ran before a second message still say how its work stands.
        for case .tool(let call) in items.reversed().lazy.map(\.body) {
            if let tests = TestRun.read(call) { answer.tests = tests; break }
        }
        answer.changes = items.changedFiles
        return answer
    }

    /// The answer's beginning as plain words, without Markdown's marks: enough to tell the answers apart.
    public static func firstLines(_ text: String, most: Int = 420) -> String {
        var out: [String] = [], length = 0, isCode = false
        for line in text.components(separatedBy: .newlines) {
            let bare = line.trimmingCharacters(in: .whitespaces)
            if bare.hasPrefix("```") { isCode.toggle(); continue }
            // Code and tables are for the whole answer.
            guard !isCode, !bare.isEmpty, !bare.hasPrefix("|"), bare.range(of: #"^[-*_=]{3,}$"#, options: .regularExpression) == nil else { continue }
            var plain = bare.replacingOccurrences(of: #"^(#{1,6}\s+|>\s+)"#, with: "", options: .regularExpression)
            plain = plain.replacingOccurrences(of: #"^[-*+]\s+"#, with: "• ", options: .regularExpression)
            plain = plain.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            plain = plain.replacingOccurrences(of: #"(\*\*|__|`)"#, with: "", options: .regularExpression)
            out.append(plain)
            length += plain.count
            if length >= most { break }
        }
        let whole = out.joined(separator: "\n")
        guard whole.count > most else { return whole }
        let cut = whole.prefix(most)
        return (cut.lastIndex(where: \.isWhitespace).map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }
}

/// Files changed by one or several of a task's agents, for looking at them beside each other.
public struct SharedFile: Equatable, Identifiable, Sendable {
    /// In the project.
    public let path: String
    /// Who changed it, in the seats' order.
    public let seats: [UUID]
    public var id: String { path }

    /// Those most of them touched first, then by name.
    public static func all(_ changed: [(seat: UUID, paths: [String])]) -> [SharedFile] {
        var who: [String: [UUID]] = [:]
        for (seat, paths) in changed { for path in paths where who[path]?.contains(seat) != true { who[path, default: []].append(seat) } }
        return who.map { SharedFile(path: $0.key, seats: $0.value) }.sorted { ($1.seats.count, $0.path) < ($0.seats.count, $1.path) }
    }
}
