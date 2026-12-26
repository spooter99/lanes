import Foundation
import LanesCore

/// Debug actions for the other makers' agents (see DebugDriver).
@MainActor
enum MakersDebug {
    /// False when the action isn't one of these.
    static func run(_ action: String, _ args: [String: String], id: UUID?, model: AppModel) -> Bool {
        let maker = args["maker"].flatMap(Mention.maker(named:))
        switch action {
        // What's in a chat, beside it; `remoteSwitch on=0|1` is its switch.
        case "inside": if let id { model.chat(id).panel = args["off"] == nil ? .inside : nil }
        case "remoteSwitch": if let id { model.switchRemote(id, on: args["on"] != "0") }
        // The model menu of a conversation, open.
        case "models": if let id { model.chat(id).choosing = args["off"] == nil }
        // Chosen, as a click there does: another maker takes over with the next message.
        case "chooseModel":
            if let id, let maker { model.choose(MakerChoice(maker: maker, model: args["model"], effort: args["effort"]), for: id) }
        case "startMaker":
            if let maker, let folder = args["folder"] { model.startMaker(maker, folder: URL(fileURLWithPath: (folder as NSString).expandingTildeInPath), message: args["text"]) }
        // The page for an agent, as from its lane in the sidebar.
        case "agentPage": if let maker { model.openSettings(maker: maker) }
        case "askBeside": if let id, let maker { model.askBeside(maker, args["text"] ?? SecondOpinion.words, from: id, name: args["text"] == nil ? SecondOpinion.title : nil) }
        // What the agents had before Lanes: a list's one opened, as a click does; or how reading one went, for pictures only.
        case "openEarlier":
            if let maker, let title = args["title"], let one = model.earlier(of: maker).first(where: { $0.title.localizedCaseInsensitiveContains(title) }) { model.openEarlier(one, with: maker) }
        case "fakePast":
            if let id { model.crew.pasts[id] = PastReading(state: args["state"] == "elsewhere" ? .openElsewhere : args["state"] == "gone" ? .gone : args["state"] == "reading" ? .reading : .read) }
        default: return false
        }
        return true
    }
}
