import Foundation
import LanesCore

/// Debug actions for a project's agent and its chats (see DebugDriver):
///
///   lead name=Launch folder=/path [by=claude|codex|…] [chats=claude|codex|…] [free=1] [text=Plan the launch]
///     (a project with its own conversation, and what the person says there first; free: it doesn't ask before it starts chats)
///   leadHeld name=Launch      (its news waits for the person, for pictures)
///   showLead name=Launch      (its conversation, in the window)
///   showChat name=Launch chat=Launch checklist
@MainActor
enum LeadDebug {
    /// False when the action isn't one of these.
    static func run(_ action: String, _ args: [String: String], model: AppModel) -> Bool {
        let project = model.projects?.last { $0.name == args["name"] }
        func maker(_ key: String) -> LanesProject.Agent { .init(maker: args[key].flatMap(Mention.maker(named:)) ?? .claude, account: args[key].flatMap(Mention.maker(named:)) ?? .claude == .claude ? model.accounts.first?.id : nil) }
        switch action {
        case "lead":
            guard let folder = args["folder"] else { return true }
            let new = LanesProject(name: args["name"] ?? "Launch", folders: [(folder as NSString).expandingTildeInPath], lead: maker("by"), worker: maker("chats"), startsFreely: args["free"] == "1")
            if model.addProject(new) { model.startChat(in: new, message: args["text"], lead: true) }
        case "leadHeld":
            guard let project, let chat = model.chats(in: project).first else { return true }
            model.leadDesk.change(project.id, at: model.place(of: project.id)) { book in
                for n in 0..<ReportBook.mostInARow {
                    (0..<2).forEach { book.saw(chat.id, $0 == 0 ? .working : .done) }
                    _ = book.take([.init(chat: chat.id, line: .init(chat: chat.id.short, title: "", what: .finished), mark: "\(n)")])
                }
                book.saw(chat.id, .working)
                book.saw(chat.id, .done)
            }
        case "showLead": if let id = project?.conversation { model.show(id) }
        case "showChat": if let project, let chat = model.chats(in: project).first(where: { model.title(of: $0.id) == args["chat"] }) { model.show(chat.id) }
        default: return false
        }
        return true
    }
}
