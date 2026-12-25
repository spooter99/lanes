import Foundation
import Testing
@testable import LanesCore

/// `LANES_TEST_OLD_DATA=<a copy of ~/Library/Application Support/Lanes> make test`: an older Lanes'
/// own lists read, and save again, with every account and conversation as it was. Give it a copy.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LANES_TEST_OLD_DATA"] != nil))
struct OlderDataTests {
    let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LANES_TEST_OLD_DATA"] ?? "/", isDirectory: true)

    private func object(_ name: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(name)))
    }

    /// Every key the older file had, with the value it had. Never prints what they are.
    private func sameKeys(_ old: [[String: Any]], _ new: [[String: Any]]) -> Bool {
        old.count == new.count && zip(old, new).allSatisfy { was, now in
            was.allSatisfy { key, value in now[key].map { NSDictionary(dictionary: [key: value]).isEqual(to: [key: $0]) } ?? false }
        }
    }

    @Test func conversationsComeThroughUnchanged() throws {
        let raw = try object("sessions.json")
        let old = try #require(raw as? [[String: Any]] ?? (raw as? [String: Any])?["sessions"] as? [[String: Any]])
        let registry = SessionRegistry(file: folder.appendingPathComponent("sessions.json"))
        let records = registry.load()
        #expect(records.count == old.count)
        try registry.save(records)
        // A plain list, as every Lanes reads: going back to an older one finds them all.
        let new = try #require(try object("sessions.json") as? [[String: Any]])
        let same = sameKeys(old, new)
        #expect(same)
        #expect(registry.load() == records)
    }

    @Test func accountsAndChoicesComeThroughUnchanged() throws {
        let old = try #require(try object("accounts.json") as? [String: Any])
        let store = AccountStore(file: folder.appendingPathComponent("accounts.json"))
        let state = try store.load()
        try store.save(state)
        let new = try #require(try object("accounts.json") as? [String: Any])
        let accounts = sameKeys(old["accounts"] as? [[String: Any]] ?? [], new["accounts"] as? [[String: Any]] ?? [])
        let preferences = sameKeys([old["preferences"] as? [String: Any] ?? [:]], [new["preferences"] as? [String: Any] ?? [:]])
        #expect(accounts)
        #expect(preferences)
    }
}
