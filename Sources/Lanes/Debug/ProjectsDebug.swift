import SwiftUI
import AppKit
import LanesCore

/// Projects, for tests and pictures without a mouse:
///
///   projects                                   the page of all of them
///   project name=… [tab=chats|context|instructions|memory|scheduled] [chat=s3] [closed=1]
///                                              opens one, at a part of its Overview, or with a chat beside it
///   projectMake title=… [goal=…] [folder=/path] [leads=0]
///   projectSet name=… [paused=0|1] [archived=0|1]
///   projectWindow show=new|settings [name=…] [folder=/path]   (that page in a window of its own, for pictures; alone, it closes it)
///   projectAdd name=… file=/path               as dropping a file or a folder on it
///   newChat name=… [text=…] [by=codex] [from=Fix rounding]   a chat of its usual agent, or another, beside its conversation; from: begins with that chat's work
///   work name=… chat=Fix rounding do=see|bringIn|undo|sortOut|removeCopy|removeNow|keepCopy|close|remove   what can be done with a chat's own copy; remove: off the list
///   say name=… text=… [chat=p-cache]           writes to the project, which begins its conversation when there's none; or to one of its chats
@MainActor
enum ProjectsDebug {
    private static var sample: NSWindow?

    static func run(_ verb: String, _ args: [String: String], model: AppModel) -> Bool {
        let project = args["name"].flatMap { name in model.projects?.first { $0.name.localizedCaseInsensitiveContains(name) } }
        switch verb {
        case "projects": model.openPage(.projects)
        case "project":
            guard let project else { return true }
            if let name = args["chat"], let id = model.records.first(where: { $0.name == name })?.id { model.openChat(id, in: project); return true }
            if args["closed"] == "1" { model.openProject(project.id); model.host(of: project).closePanel(); return true }
            if let tab = args["tab"].flatMap(OverviewTab.init) { model.openOverview(project.id, at: tab) } else { model.openProject(project.id) }
        case "projectMake":
            var draft = ProjectDraft(folder: args["folder"].map { URL(fileURLWithPath: $0) }, color: .blue, name: args["title"] ?? "", goal: args["goal"] ?? "")
            draft.coordinates = args["leads"] != "0"
            (draft.lead, draft.worker) = (model.usualAgent, model.usualAgent)
            model.make(draft)
        case "projectSet":
            guard let project else { return true }
            if let value = args["paused"] { model.setPaused(project.id, value == "1") }
            if let value = args["archived"] { model.setArchived(project.id, value == "1") }
        case "projectAdd":
            if let project, let file = args["file"] { ProjectIntake.add([URL(fileURLWithPath: file)], to: project.id, model) { _ in .both } }
        case "newChat":
            guard let project else { return true }
            let from = args["from"].flatMap { title in model.chats(in: project).first { model.title(of: $0.id) == title }?.id }
            model.newChat(in: project.id, agent: args["by"].flatMap(Mention.maker(named:)).map { .init(maker: $0) }, message: args["text"], from: from)
        case "work":
            guard let project, let id = model.chats(in: project).first(where: { model.title(of: $0.id) == args["chat"] })?.id else { return true }
            let actions: [String: WorkNotice.Action] = ["see": .see, "bringIn": .bringIn(more: false), "undo": .undo, "sortOut": .sortOut, "removeCopy": .removeCopy, "removeNow": .removeNow, "keepCopy": .keepCopy, "close": .close]
            if args["do"] == "remove" { model.askToRemove(id) } else if let action = actions[args["do"] ?? ""] { Task { await model.act(action, on: id) } }
        case "say":
            guard let project, let text = args["text"] else { return true }
            if let name = args["chat"] { if let id = model.records.first(where: { $0.project == project.id && $0.name == name })?.id { model.sendMessage(text, to: id) }; return true }
            if let conversation = model.conversation(of: project) { model.sendMessage(text, to: conversation) } else { model.beginProject(project.id, saying: text) }
        case "projectWindow":
            sample?.close()
            sample = nil
            let page: AnyView? = switch args["show"] {
            case "new":
                AnyView(NewProjectSheet(draft: ProjectDraft(folder: args["folder"].map { URL(fileURLWithPath: $0) }, color: .teal, name: args["title"] ?? "", goal: args["goal"] ?? "")))
            case "settings": project.map { AnyView(ProjectSettingsSheet(id: $0.id, height: args["height"].flatMap(Double.init) ?? 620)) }
            default: nil
            }
            guard let page else { return true }
            let window = NSWindow(contentViewController: NSHostingController(rootView: page.modifier(LanesLook(window: false)).environment(model)))
            window.isReleasedWhenClosed = false
            window.title = "Sample"
            window.orderFront(nil)
            sample = window
        default: return false
        }
        return true
    }
}
