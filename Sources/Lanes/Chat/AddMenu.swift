import SwiftUI
import AppKit
import LanesCore

/// "+": what can go with a message, and what else can be done from here.
struct AddMenu: View {
    @Environment(AppModel.self) private var model
    @Binding var files: [URL]
    @Binding var text: String
    var folder: URL?
    /// The account's own folder, for the skills the person added.
    var configFolder: URL?
    /// The conversation, once there is one.
    var chat: ChatStore?
    /// Puts the cursor back in the box.
    let focus: () -> Void
    @State private var skills: [OwnCommand] = []

    var body: some View {
        Menu {
            Button("Add files…", systemImage: "paperclip", action: chooseFiles)
            Button("Take a screenshot", systemImage: "camera.viewfinder", action: takeScreenshot)
            if PastedPicture.onClipboard {
                Button("Add the copied picture", systemImage: "photo.on.rectangle") { if let picture = PastedPicture.save(from: .general) { files.append(picture) }; focus() }
            }
            if folder != nil { Button("Name a file in this project", systemImage: "at") { write("@") } }
            if let chat, model.maker(of: chat.id) == .claude { Button("Let Claude use another folder…", systemImage: "folder.badge.plus", action: addFolder) }
            Divider()
            Button("Commands", systemImage: "slash.circle") { text = "/" + text.drop { $0 == "/" }; focus() }
            if !skills.isEmpty {
                Menu("Skills", systemImage: "wand.and.stars") {
                    ForEach(skills, id: \.name) { skill in
                        // Written in the box, not sent: most of them want a word about what to do.
                        Button { text = skill.name + " " + text; focus() } label: {
                            Text(skill.name.dropFirst())
                            if !skill.what.isEmpty { Text(skill.what.count > 70 ? skill.what.prefix(68) + "…" : skill.what) }
                        }
                    }
                }
            }
            if let chat, !chat.isEmpty { Button("Ask on the side", systemImage: "bubble.left.and.bubble.right") { model.askOnTheSide("", in: chat.id) } }
            Button("Connections…", systemImage: "point.3.connected.trianglepath.dotted") { model.openSettings(.connections) }
            Divider()
            Button("Dictate", systemImage: "mic", action: dictate)
        } label: {
            Image(systemName: "plus").font(.system(size: 14))
        }
        .modifier(QuietMenu())
        .help("Add files, a screenshot, a folder or a skill. You can also drop or paste files.")
        .accessibilityLabel("Add")
        .task(id: "\(configFolder?.path ?? "")|\(folder?.path ?? "")") {
            guard let configFolder, let folder else { return }
            skills = await Task.detached { OwnCommand.list(configFolder: configFolder, project: folder).filter(\.isSkill) }.value
        }
    }

    private func write(_ mark: String) {
        text += (text.isEmpty || text.last?.isWhitespace == true ? "" : " ") + mark
        focus()
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.message = "Choose files, pictures or folders to look at"
        panel.prompt = "Add"
        if let folder { panel.directoryURL = folder }
        if panel.runModal() == .OK { for url in panel.urls where !files.contains(url) { files.append(url) } }
        focus()
    }

    /// Claude Code's `/add-dir`: for this conversation, and it may ask to be sure.
    private func addFolder() {
        guard let chat else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose a folder Claude may read and change, besides the conversation's own"
        panel.prompt = "Add"
        if let folder { panel.directoryURL = folder.deletingLastPathComponent() }
        if panel.runModal() == .OK, let url = panel.url { model.sendCommand("/add-dir \(url.path)", to: chat.id) }
        focus()
    }

    /// macOS's own: drag across a part of the screen, or press Space for a window. Escape leaves it.
    private func takeScreenshot() {
        guard let file = PastedPicture.newFile(named: "screenshot") else { return }
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-i", file.path]
        capture.terminationHandler = { _ in
            Task { @MainActor in
                if FileManager.default.fileExists(atPath: file.path) {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                    files.append(file)
                }
                focus()
            }
        }
        do { try capture.run() } catch { model.banner = "macOS couldn't take a screenshot: \(error.localizedDescription)" }
    }

    /// The Mac's own dictation, which types in the box. It asks to be switched on the first time.
    private func dictate() {
        focus()
        // Once the cursor is there.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { NSApp.sendAction(Selector(("startDictation:")), to: nil, from: nil) }
    }
}
