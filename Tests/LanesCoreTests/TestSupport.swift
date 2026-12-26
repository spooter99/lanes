import Foundation
@testable import LanesCore

/// A temporary folder that's removed when the test ends.
final class TempDir {
    let url: URL

    init(_ name: String = "lanes-test", in place: URL = FileManager.default.temporaryDirectory) {
        let created = place
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: created, withIntermediateDirectories: true)
        // The real path, /private included, the way Claude Code sees it.
        url = ProjectKey.realPath(created)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func path(_ relative: String) -> URL { url.appendingPathComponent(relative) }

    @discardableResult
    func write(_ relative: String, _ text: String) -> URL {
        let file = path(relative)
        try! FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! text.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    func mkdir(_ relative: String) -> URL {
        let dir = path(relative)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func read(_ relative: String) -> String? {
        try? String(contentsOf: path(relative), encoding: .utf8)
    }

    func json(_ relative: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: path(relative)) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

/// Real `claude --version`/status output captured on the owner's Mac (4 Nov 2026),
/// with emails, ids and paths replaced.
enum Fixtures {
    static let authSignedIn = """
    {
      "loggedIn": true,
      "authMethod": "claude.ai",
      "apiProvider": "firstParty",
      "analyticsDisabled": false,
      "projectsDirectory": "/Users/example/.claude-work/projects",
      "configDirectory": "/Users/example/.claude-work",
      "loginExpiresAt": "2026-12-03T18:41:40.658Z",
      "email": "person@example.com",
      "orgId": "00000000-0000-0000-0000-000000000000",
      "orgName": "person@example.com's Organization",
      "subscriptionType": "max"
    }
    """

    static let authSignedOut = """
    {
      "loggedIn": false,
      "authMethod": "none",
      "apiProvider": "firstParty",
      "analyticsDisabled": false,
      "projectsDirectory": "/Users/example/.claude/projects",
      "configDirectory": "/Users/example/.claude",
      "loginExpiresAt": null
    }
    """

    static let agents = """
    [
     {"id":"12ce392b","cwd":"/Users/example/dev/app","kind":"background","startedAt":1785350220000,
      "sessionId":"11111111-1111-1111-1111-111111111111","name":"fix the flaky test","state":"blocked"},
     {"pid":40039,"cwd":"/Users/example/dev/app","kind":"interactive","startedAt":1793810536032,
      "sessionId":"22222222-2222-2222-2222-222222222222","name":"app-fd","status":"idle"},
     {"pid":30992,"cwd":"/Users/example/dev/site","kind":"interactive","startedAt":1793811664091,
      "status":"waiting","waitingFor":"permission prompt","futureField":42}
    ]
    """

    /// From code.claude.com/docs/en/statusline (shape), values made up.
    static let statusLine = """
    {"session_id":"abc","model":{"id":"claude-opus","display_name":"Opus"},
     "rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1738425600},
                    "seven_day":{"used_percentage":100,"resets_at":1738900000}}}
    """
}

extension Process {
    /// Not `waitUntilExit`: for a program that ends quickly it can wait for ever, and all the other tests with it.
    func waitForEnd() { while isRunning { usleep(2_000) } }
}
