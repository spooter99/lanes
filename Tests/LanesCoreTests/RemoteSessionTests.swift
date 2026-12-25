import Foundation
import Testing
@testable import LanesCore

@Suite struct RemoteSessionTests {
    @Test func aLinkIsFoundHoweverItsPasted() {
        for text in ["https://claude.ai/code/session_01AbC-9", "claude.ai/code/session_01AbC-9?m=0", " it's here: https://claude.ai/code/session_01AbC-9. ",
                     "session_01AbC-9", "<https://claude.ai/code/session_01AbC-9#top>", "افتح https://claude.ai/code/session_01AbC-9، شكرا"] {
            #expect(RemoteSession.id(in: text) == "session_01AbC-9", "\(text)")
        }
        #expect(RemoteSession.id(in: "https://claude.ai/code/cse_9") == nil)
        #expect(RemoteSession.id(in: "https://claude.ai/code/cse_01AbC9") == "cse_01AbC9")
    }

    @Test func nothingElseIsOpened() {
        for text in ["", "https://claude.ai/code", "https://claude.ai/chat/session_01AbC", "https://claude.ai.example.com/code/session_01AbC",
                     "https://example.com/code/session_01AbC", "file:///code/session_01AbC", "session_../../x", "session_é1234567"] {
            #expect(RemoteSession.id(in: text) == nil, "\(text)")
        }
    }

    @Test func itOpensItsOwnPage() {
        #expect(RemoteSession(id: "session_01AbC", name: "Shop").url.absoluteString == "https://claude.ai/code/session_01AbC")
    }

    @Test func anAccountKeepsThemAndAnOlderFileHasNone() throws {
        var account = Account(name: "Work", color: .teal, folder: .standard)
        account.remoteSessions = [RemoteSession(id: "session_01AbC", name: "Shop on Sam's Mac", addedAt: Date(timeIntervalSince1970: 1_700_000_000))]
        let data = try JSONEncoder().encode(account)
        #expect(try JSONDecoder().decode(Account.self, from: data).remoteSessions == account.remoteSessions)
        var older = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        older["remoteSessions"] = nil
        #expect(try JSONDecoder().decode(Account.self, from: JSONSerialization.data(withJSONObject: older)).remoteSessions.isEmpty)
    }
}
