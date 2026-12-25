import Foundation
import Testing
@testable import LanesCore

/// Reads a real config folder, only when asked (`LANES_TEST_HISTORY_FOLDER=<folder>`): how long the
/// list of conversations and the longest conversation take. Prints counts and times, never content.
struct RealHistoryCheck {
    static let folder = ProcessInfo.processInfo.environment["LANES_TEST_HISTORY_FOLDER"]

    @Test(.enabled(if: RealHistoryCheck.folder != nil))
    func realFoldersAreQuickToRead() throws {
        let config = URL(fileURLWithPath: try #require(Self.folder), isDirectory: true)
        let clock = ContinuousClock()
        var history = ConversationHistory()
        let first = clock.measure { history = ConversationHistory().updated(configFolder: config) }
        let again = clock.measure { _ = history.updated(configFolder: config) }
        print("history: \(history.entries.count) conversations in \(first), again in \(again)")
        guard let longest = history.entries.values.max(by: { $0.size < $1.size }),
              let file = ClaudeSessionFiles.transcript(configFolder: config, conversationId: longest.id) else { return }
        var chat = ChatTranscript()
        let read = clock.measure { chat = ChatTranscript().updated(from: file) }
        var entries: [ChatEntry] = []
        let grouped = clock.measure { entries = ChatEntry.entries(chat.items) }
        print("longest: \(longest.size / 1_000_000) MB, \(chat.items.count) items in \(read), \(entries.count) rows in \(grouped)")
        #expect(!chat.items.isEmpty)
    }
}
