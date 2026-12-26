import Foundation

/// A tool's call with its arguments read and checked.
public enum ToolAsk: Equatable, Sendable {
    public struct Start: Equatable, Sendable {
        public var title: String, task: String
        /// "codex"; nil for the project's usual.
        public var agent: String?
        public var model: String?
        public var effort: String?
        public var ownCopy: Bool?
        /// The chat whose work it begins from.
        public var from: String?

        public init(title: String, task: String, agent: String? = nil, model: String? = nil, effort: String? = nil, ownCopy: Bool? = nil, from: String? = nil) {
            (self.title, self.task, self.agent, self.model, self.effort, self.ownCopy, self.from) = (title, task, agent, model, effort, ownCopy, from)
        }
    }
    public enum File: Equatable, Sendable { case text(String, name: String), copy(of: String, name: String?) }

    case listAgents
    case listChats(resolved: Bool)
    case startChat(Start)
    case readChat(String, everything: Bool)
    case messageChat(String, String)
    case stopChat(String)
    case resolveChat(String, reopen: Bool)
    case addFile(File)
    case waitForChats([String], minutes: Double)

    /// What's wrong with a call, for the agent to put right.
    public struct Problem: Error, Equatable, Sendable {
        public let words: String
        public init(_ words: String) { self.words = words }
    }

    public static func read(_ tool: String, _ arguments: Data) throws -> ToolAsk {
        let given = (try? JSONSerialization.jsonObject(with: arguments)) as? [String: Any] ?? [:]
        func text(_ key: String) -> String? {
            let words = (given[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return words?.isEmpty == false ? words : nil
        }
        func needed(_ key: String) throws -> String {
            guard let words = text(key) else { throw Problem("\(tool) needs “\(key)”.") }
            return words
        }
        // Some models write yes and no as words.
        func yes(_ key: String) -> Bool? { given[key] as? Bool ?? text(key).flatMap { Bool($0.lowercased()) } }
        switch tool {
        case "list_agents": return .listAgents
        case "list_chats": return .listChats(resolved: yes("include_resolved") ?? false)
        case "start_chat":
            return .startChat(Start(title: try needed("title"), task: try needed("task"), agent: text("agent")?.lowercased(), model: text("model"), effort: text("effort")?.lowercased(), ownCopy: yes("own_copy"), from: text("from_chat")))
        case "read_chat": return .readChat(try needed("chat"), everything: yes("everything") ?? false)
        case "message_chat": return .messageChat(try needed("chat"), try needed("message"))
        case "stop_chat": return .stopChat(try needed("chat"))
        case "resolve_chat": return .resolveChat(try needed("chat"), reopen: yes("reopen") ?? false)
        case "add_file":
            switch (given["text"] as? String, text("path")) {
            case (let words?, nil): return .addFile(.text(words, name: try needed("name")))
            case (nil, let path?): return .addFile(.copy(of: path, name: text("name")))
            default: throw Problem("add_file needs either “text” or “path”.")
            }
        case "wait_for_chats":
            let minutes = (given["minutes"] as? NSNumber)?.doubleValue ?? text("minutes").flatMap(Double.init) ?? ToolList.usualWait
            let chats = given["chats"] as? [String] ?? text("chats").map { [$0] } ?? []
            return .waitForChats(chats, minutes: min(max(minutes, 0), ToolList.longestWait))
        default: throw Problem("There's no tool called \(tool).")
        }
    }
}
