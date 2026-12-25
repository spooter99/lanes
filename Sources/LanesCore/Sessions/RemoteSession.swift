import Foundation

/// A session that runs on another computer, or in the cloud, with a claude.ai/code page of its own:
/// kept under the account it belongs to, by the link Claude Code shows there. Lanes only opens that
/// page, in the account's browser.
public struct RemoteSession: Codable, Identifiable, Equatable, Hashable, Sendable {
    /// claude.ai's id for it: `session_…`.
    public var id: String
    public var name: String
    public var addedAt: Date

    public init(id: String, name: String, addedAt: Date = Date()) {
        (self.id, self.name, self.addedAt) = (id, name, addedAt)
    }

    public var url: URL { ClaudeSessionFiles.remoteURL(sessionId: id) }

    /// The session a pasted link is for, perhaps with words around it: "it's here: claude.ai/code/session_1a2b".
    public static func id(in text: String) -> String? {
        for word in text.split(whereSeparator: { $0.isWhitespace || "<>()\"'".contains($0) }) {
            var link = String(word)
            while let last = link.last, ".,;:!؟،".contains(last) { link.removeLast() }
            if ClaudeSessionFiles.isRemoteSessionId(link) { return link }
            if !link.contains("://") { link = "https://" + link }
            if let id = ClaudeSessionFiles.remoteSessionId(inLink: link) { return id }
        }
        return nil
    }
}
