import Foundation

/// Debug output must never show who's signed in (AGENTS.md). While a debug aid that
/// writes files is on (the state file, actions or snapshots), Lanes shows every email as
/// "…@domain", in its windows and in the terminal text it saves. Otherwise `text` changes
/// nothing.
enum Redaction {
    static let isOn: Bool = {
        let environment = ProcessInfo.processInfo.environment
        return ["LANES_DEBUG_STATE_FILE", "LANES_DEBUG_ACTION_FILE", "LANES_DEBUG_SNAPSHOT_DIR"]
            .contains { !(environment[$0] ?? "").isEmpty }
    }()

    private static let email = try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+'-]+@([A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+)"#)

    /// The text as the windows show it: emails reduced while redaction is on.
    static func text(_ text: String) -> String {
        isOn ? scrub(text) : text
    }

    /// The text with each email reduced to its domain, for files a debug aid writes.
    static func scrub(_ text: String) -> String {
        email.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "…@$1")
    }
}
