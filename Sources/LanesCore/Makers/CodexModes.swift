import Foundation

/// How freely Codex acts: its own approval, sandbox and plan settings, sent with every message.
/// Its "danger-full-access" isn't here on purpose.
struct CodexMode: Equatable {
    enum Sandbox: Equatable { case looksOnly, folder }

    let mode: MakerMode
    /// When it asks: Codex's own word.
    let approval: String
    let sandbox: Sandbox
    var plans = false

    // Not Codex's "untrusted", which asks about nearly every command: with it Codex turns down whatever needs more
    // than its sandbox allows, so a yes to "npm install" would still leave it without the internet.
    static let ask = CodexMode(mode: MakerMode(id: "ask", name: "Ask first", what: "Looks around, and runs commands that change nothing. Asks before it changes a file, writes anything else or goes online.", kind: .ask),
                               approval: "on-request", sandbox: .looksOnly)
    static let edits = CodexMode(mode: MakerMode(id: "edits", name: "Accept edits", what: "Changes files in this folder and runs commands without asking. Its sandbox stops them from writing elsewhere or going online: for that it asks.", kind: .edits),
                                 approval: "on-request", sandbox: .folder)
    static let plan = CodexMode(mode: MakerMode(id: "plan", name: "Plan", what: "Looks around and writes a plan. It can't change files unless you allow it.", kind: .plan),
                                approval: "on-request", sandbox: .looksOnly, plans: true)
    static let look = CodexMode(mode: MakerMode(id: "look", name: "Look only", what: "Reads and answers. It can't change files, its commands can't go online, and it never asks to.", kind: .never),
                                approval: "never", sandbox: .looksOnly)

    /// The ones to choose from. Older versions can't plan.
    static func all(onlyLooks: Bool, canPlan: Bool) -> [CodexMode] { onlyLooks ? [look] : canPlan ? [ask, edits, plan] : [ask, edits] }

    /// - Parameter folders: others it may write in. The conversation's own counts by itself, and the temporary ones.
    func policy(folders: [String] = []) -> [String: Any] {
        switch sandbox {
        case .looksOnly: ["type": "readOnly", "networkAccess": false]
        case .folder: ["type": "workspaceWrite", "writableRoots": folders, "networkAccess": false, "excludeTmpdirEnvVar": false, "excludeSlashTmp": false]
        }
    }
}
