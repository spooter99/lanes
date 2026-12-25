import Foundation
import Testing
@testable import LanesCore

@Suite struct ChatFindTests {
    private let said: [ChatEntry] = {
        var run = ToolCall(kind: .command, title: "Run the tests", detail: "npm test")
        run.output = "12 passed"
        return [
            .message(ChatItem(id: "a", body: .user(text: "The Total is off by a cent", images: []))),
            .steps(id: "b", items: [ChatItem(id: "b1", body: .thinking(seconds: 3)), ChatItem(id: "b2", body: .tool(run)),
                                    ChatItem(id: "b3", body: .tool(ToolCall(kind: .todos, title: "Fix the total", detail: "")))]),
            .message(ChatItem(id: "c", body: .text("The café total is **right** now"))),
            .artifact(id: "d", ArtifactLink(title: "receipt.html", path: "/p/receipt.html")),
        ]
    }()

    @Test func findsWordsWhateverTheirCapitalsAndAccents() {
        #expect(ChatFind.entries(said, with: "total") == ["a", "c"])
        #expect(ChatFind.entries(said, with: " CAFE ") == ["c"])
        #expect(ChatFind.entries(said, with: "run the") == ["steps-b"])
        // Only what the row shows: a match nobody can see looks like a mistake.
        #expect(ChatFind.entries(said, with: "npm").isEmpty)
        #expect(ChatFind.entries(said, with: "receipt") == ["artifact-d"])
    }

    @Test func nothingToLookForFindsNothing() {
        #expect(ChatFind.entries(said, with: "  ").isEmpty)
        #expect(ChatFind.entries(said, with: "refund").isEmpty)
    }
}

@Suite struct QuestionRowsTests {
    private let wide = String(repeating: "─", count: 90)

    @Test func startsUnderTheLineOverTheQuestion() {
        #expect(QuestionRows.find(in: ["Earlier words", wide, "", " Bash command", "  npm test", " ❯ 1. Yes", "   2. No", ""]) == 3...6)
    }

    /// A short line with the row's empty cells after it once counted as the long one, so the card
    /// showed what was said before the question too.
    @Test func aShortLineIsNotTheQuestions() {
        let short = "────" + String(repeating: " ", count: 80)
        #expect(QuestionRows.find(in: ["  >", short, "  manual mode on", wide, " Bash command", " ❯ 1. Yes", "   2. No"]) == 4...6)
    }

    @Test func inANarrowPaneTheLineIsAsLongAsThePane() {
        let narrow = String(repeating: "─", count: 26)
        #expect(QuestionRows.find(in: ["  ? for shortcuts         ", narrow, " Bash command             ", " ❯ 1. Yes                 ", "   2. No"]) == 2...4)
    }

    @Test func withoutALineItsAllOfIt() {
        #expect(QuestionRows.find(in: ["", "Do you trust this folder?", " ❯ 1. Yes", ""]) == 1...2)
        #expect(QuestionRows.find(in: ["", "  ", "\0"]) == nil)
    }
}
