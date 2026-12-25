import Foundation
import Testing
@testable import LanesCore

/// What Claude writes, and what Claude Code saves, can be anything: half a line, a table with no end,
/// a program's bytes. None of it may end Lanes or hold it up.
@Suite("Odd input")
struct OddInputTests {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (state ^ (state >> 33)) &* 0xff51afd7ed558ccd
        }
    }

    private static let pieces = ["", " ", "\n", "\n\n", "\t", "\r", "\r\n", "#", "## ", ">", "> ", "- ", "* ", "12. ", "1", "[ ] ", "[x](", "](", ")", "**", "*", "_", "`", "```", "```ts\n", "~~~", "|", "|--|", "|:-:|\n",
                                 "a", "word", "مرحبا", "שלום", "👨‍👩‍👧", "\u{200F}", "e\u{301}", "\u{0}", "\u{1b}[31m", "\u{1b}]0;x\u{7}", "<", "</b>", "<b class='x'>", "<!--", "/*", "*/", "//", "\"", "'", "\\", "${", "}", "{", "0x", "1.5e", "#fff",
                                 "@", "@/a b", "@\"/a", "http://", "http://localhost:", "https://x.y/z).", ",", ";", ":", "=", "$", "<task-notification>", "<task-id>", "</task-id>", "<command-name>", "«", "»", "─", "❯ 1. ", "?", "…"]

    @Test func nothingWrittenEndsLanes() {
        var random = Seeded(state: 7)
        let languages = ["ts", "swift", "py", "html", "css", "json", "yaml", "sh", "sql", "rs", "lua", "", "zzz"]
        for _ in 0..<4_000 {
            let text = (0..<Int.random(in: 0..<24, using: &random)).map { _ in Self.pieces.randomElement(using: &random)! }.joined()
            let blocks = ChatMarkdown.blocks(text)
            var growing = GrowingMarkdown()
            _ = growing.blocks(String(text.prefix(text.count / 2)))
            #expect(growing.blocks(text) == blocks, "\(text.debugDescription)")
            for count in [0, 1, text.count / 2, text.count + 1] { _ = LiveText.upTo(count, of: text) }
            for token in CodeTokens.tokens(in: text, language: languages.randomElement(using: &random)!) {
                #expect(token.range.location >= 0 && NSMaxRange(token.range) <= text.utf16.count)
            }
            _ = ChatTranscript.tidy(ChatTranscript.plain(text))
            _ = SideTask.endings(in: text)
            _ = DelimitedText.rows(text)
            _ = AttachedFiles(text)
            _ = LocalSite.first(in: text)
            _ = StatusWords.asks(text)
            _ = FuzzyMatch.score(text, in: "Fix the total")
            _ = FuzzyMatch.score("fix", in: text)
            let split = MessageFiles.split(text)
            if split.files.isEmpty { #expect(split.text == text) }
            let rows = text.components(separatedBy: "\n")
            if let found = QuestionRows.find(in: rows) { #expect(rows.indices.contains(found.lowerBound) && rows.indices.contains(found.upperBound)) }
            _ = PermissionMode.menuIsOpen(screen: rows)
        }
    }

    /// A conversation's file, cut and mixed up anywhere: what still reads, reads, and adding to it goes on.
    @Test func noFileEndsLanes() throws {
        let dir = TempDir("odd")
        let lines = [
            #"{"type":"user","uuid":"u1","message":{"role":"user","content":"hello"}}"#,
            #"{"type":"assistant","uuid":"a1","message":{"role":"assistant","content":[{"type":"text","text":"hi"},{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"/x","old_string":3}}]}}"#,
            #"{"type":"user","uuid":"u2","parentUuid":"u1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":[{"type":"text"}]}]},"toolUseResult":{"filePath":"/x","structuredPatch":[{"lines":["+a","","\\ No newline"]}]}}"#,
            #"{"type":"user","uuid":"u3","parentUuid":"u1","message":{"role":"user","content":"again"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t2","name":"TaskCreate","input":{}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t2","content":"Task #1"}]},"toolUseResult":"text"}"#,
            #"{"type":"ai-title","aiTitle":7}"#, "null", "[]", "{", "\u{0}", #"{"type":"system","subtype":"compact_boundary"}"#,
        ]
        var random = Seeded(state: 11)
        for round in 0..<300 {
            var bytes = Data(lines.shuffled(using: &random).joined(separator: "\n").utf8)
            // Bytes that aren't text, and an end in the middle of a line.
            for _ in 0..<3 { bytes[Int.random(in: 0..<bytes.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            let cut = Int.random(in: 0..<bytes.count, using: &random), file = dir.path("\(round % 5).jsonl")
            try bytes[..<cut].write(to: file)
            let first = ChatTranscript().updated(from: file, newest: UInt64.random(in: 1...600, using: &random)), titles = TranscriptTitles().updated(from: file)
            try bytes.write(to: file)
            let then = first.updated(from: file)
            #expect(then.offset <= UInt64(bytes.count) && titles.updated(from: file).offset <= UInt64(bytes.count))
            _ = ChatRow.rows(ChatEntry.entries(then.items)[...], working: true)
            _ = LiveText.read(bytes)
            _ = ConversationHistory.read(file, id: "x", date: Date(), size: bytes.count)
            _ = SessionReport.parse(bytes)
        }
    }

    /// Long enough to notice, if anything went back over it again and again.
    @Test(.timeLimit(.minutes(1))) func longInputIsQuick() {
        let long = [String(repeating: "word ", count: 60_000), String(repeating: "`a` **b** [c](d) ", count: 12_000), String(repeating: "- a\n", count: 20_000), String(repeating: "| a | b |\n", count: 10_000),
                    String(repeating: "x\n\n", count: 20_000), String(repeating: "\"", count: 60_000), String(repeating: "/* ", count: 40_000), String(repeating: "<a ", count: 40_000), String(repeating: "'", count: 60_000), String(repeating: "[", count: 60_000)]
        for text in long {
            let start = Date()
            _ = ChatMarkdown.blocks(text)
            for language in ["ts", "html", "css", "json", "yaml", "rs", "sql"] { _ = CodeTokens.tokens(in: text, language: language) }
            _ = ChatTranscript.plain(ChatTranscript.tidy(text))
            _ = LiveText.upTo(text.count - 1, of: text)
            #expect(Date().timeIntervalSince(start) < 6, "\(text.prefix(12))")
        }
    }
}
