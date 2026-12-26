import Foundation
import Testing
@testable import LanesCore

@Suite("What's in a chat") struct InsideTests {
    /// Word for word from Claude Code 2.1.358 (the session's id is made up).
    private let panel = """
    Remote Control

    This session is available in the Claude mobile app and at
    https://claude.ai/code/session_01AbCdEf.

      Disconnect this session
      Show QR code   Scan with your phone to open this session
    ❯ Continue

    ↑/↓ to navigate · enter to select · esc to close
    """

    @Test func theWayToDisconnectIsReadFromTheScreen() {
        func steps(_ text: String) -> Int? { RemotePanel.read(screen: text.components(separatedBy: "\n"))?.toDisconnect }
        #expect(steps(panel) == -2)
        #expect(steps(panel.replacingOccurrences(of: "❯ Continue", with: "  Continue").replacingOccurrences(of: "  Disconnect this", with: "❯ Disconnect this")) == 0)
        // Anything else on the screen gets no keys.
        #expect(steps("❯ Try \"fix the tests\"\n\n  ? for shortcuts") == nil)
        #expect(steps(panel.replacingOccurrences(of: "❯", with: " ")) == nil)
        #expect(steps(panel.replacingOccurrences(of: "Disconnect this session", with: "Something else")) == nil)
        #expect(steps("Claude: choose “Disconnect this session” in Remote Control") == nil)
    }

    @Test func filesThatWentBackAndForth() {
        func said(_ id: String, _ text: String, _ minute: Double) -> ChatItem { ChatItem(id: id, date: Date(timeIntervalSince1970: minute * 60), body: .user(text: text, images: [])) }
        var sent = ToolCall(kind: .sent, title: "Sent 2 files", detail: "")
        (sent.state, sent.files) = (.done, [SentFile(path: "/p/plan.pdf"), SentFile(path: "/p/data.csv")])
        var unsent = sent
        unsent.state = .failed
        unsent.files = [SentFile(path: "/p/never.txt")]
        let items = [said("1", MessageFiles.join("Look at these", files: ["/u/a.png", "/u/my notes.txt"]), 1), ChatItem(id: "2", date: Date(timeIntervalSince1970: 120), body: .tool(sent)),
                     ChatItem(id: "3", body: .tool(unsent)), said("4", MessageFiles.join("Again", files: ["/u/a.png"]), 4), said("5", "@src/cart.ts\nfix it", 5)]
        let files = PassedFile.all(in: items)
        #expect(files.map(\.id) == ["to /u/a.png", "from /p/data.csv", "from /p/plan.pdf", "to /u/my notes.txt"])
        #expect(files[0].date == Date(timeIntervalSince1970: 240) && files[3].name == "my notes.txt")
    }
}
