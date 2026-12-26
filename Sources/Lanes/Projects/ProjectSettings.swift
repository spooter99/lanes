import SwiftUI
import AppKit
import LanesCore

/// One project's settings. They save as they're changed.
struct ProjectSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    var height: CGFloat = 620
    @State private var name = ""
    @State private var goal = ""

    var body: some View {
        if let project = model.project(id) {
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    ProjectIconButton(symbol: bind(\.symbol), color: bind(\.color), size: 30)
                    Text(project.name).font(Theme.title(17)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    Button("Done") { finish() }.buttonStyle(QuietButtonStyle()).keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 14)
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        about(project)
                        agents(project)
                        running(project)
                        folders(project)
                        away(project)
                    }
                    .padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 28)
                }
            }
            .frame(width: 560, height: height).background(Theme.canvas)
            .onAppear {
                (name, goal) = (project.name, project.goal)
                // Nothing is being changed yet: a key pressed by chance isn't the project's new name.
                DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) }
            }
            .onDisappear(perform: keepWords)
            .onExitCommand { finish() }
        }
    }

    private func finish() { keepWords(); dismiss() }

    /// An empty name isn't one.
    private func keepWords() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines), aim = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        model.updateProject(id) { if !clean.isEmpty { $0.name = clean }; $0.goal = aim }
    }

    private func bind<Value>(_ path: WritableKeyPath<LanesProject, Value>) -> Binding<Value> {
        let usual = LanesProject(name: "")
        return Binding(get: { (model.project(id) ?? usual)[keyPath: path] }, set: { value in model.updateProject(id) { $0[keyPath: path] = value } })
    }

    private func about(_ project: LanesProject) -> some View {
        RowGroup {
            SettingRow(title: "Name") { TextField("", text: $name).quietField().accessibilityLabel("Name").frame(width: 380).onSubmit(keepWords) }
            RowLine()
            SettingRow(title: "Goal") { TextField("", text: $goal, axis: .vertical).lineLimit(1...3).prompt("What it's for, in a line", shown: goal.isEmpty).quietField(grows: true).accessibilityLabel("Goal").frame(width: 380).onSubmit(keepWords) }
        }
    }

    private func agents(_ project: LanesProject) -> some View {
        PageSection(title: "Who does the work") {
            RowGroup {
                SwitchRow(title: "\(project.lead.maker.name) leads this project", detail: "You talk to it in one conversation, and it starts chats for the work.", isOn: bind(\.coordinates))
                if project.coordinates {
                    RowLine()
                    SettingRow(title: "Who leads", detail: model.conversation(of: project) == nil ? nil : "For its next conversation. To change it now, choose a model under the writing box.") { AgentButton(agent: bind(\.lead), project: project) }
                }
                RowLine()
                SettingRow(title: "Usual agent for chats", detail: "Unless you or the project ask for another. Its company gets what a chat is told, with the project's instructions and memory.") { AgentButton(agent: bind(\.worker), project: project) }
            }
        }
    }

    private func running(_ project: LanesProject) -> some View {
        let folder = model.folder(of: project), canCopy = Worktree.isPossible(in: folder)
        return PageSection(title: "How it runs") {
            RowGroup {
                SwitchRow(title: "Each chat works in its own copy", detail: canCopy ? "Of \(folder.folderName), so chats at work at once don't get in each other's way. You bring in what each one made, with a click."
                    : project.folders.isEmpty ? "For a project whose main folder uses git. This one's chats share a folder that Lanes keeps." : "\(folder.folderName) doesn't use git, so its chats work in the folder itself.", isOn: bind(\.ownCopies))
                    .disabled(!canCopy)
                if project.coordinates {
                    RowLine()
                    SwitchRow(title: "Finished chats report back", detail: "The project's conversation hears when one is done or stuck, and says so.", isOn: bind(\.reports))
                    RowLine()
                    SwitchRow(title: "Start chats without asking", detail: "On, it also picks who gets the work, and so which company. Off, it asks you before it starts one, writes to one or stops one.", isOn: bind(\.startsFreely))
                }
            }
            if project.coordinates || !project.folders.isEmpty { Text("Conversations at work now hear about changes here when they next start.").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary) }
        }
    }

    private func folders(_ project: LanesProject) -> some View {
        PageSection(title: "Folders") {
            Button("Add…") { ProjectIntake.add(ProjectChooser.choose(folders: true), to: id, model) }.buttonStyle(QuietButtonStyle(compact: true))
        } content: {
            RowGroup {
                if project.folders.isEmpty {
                    Text("None of yours. Its chats work in a folder of their own that Lanes keeps.").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).padding(14)
                } else { VStack(spacing: 0) { ForEach(project.folders, id: \.self) { ProjectFolderLine(path: $0, project: project) } }.padding(4) }
            }
        }
    }

    private func away(_ project: LanesProject) -> some View {
        PageSection(title: "Stopping") {
            RowGroup {
                SettingRow(title: project.paused ? "Paused" : "Pause", detail: "Nothing starts and nothing reports. Chats already at work finish what they're at.") {
                    Button(project.paused ? "Resume" : "Pause") { model.setPaused(id, !project.paused) }.buttonStyle(QuietButtonStyle())
                }
                RowLine()
                SettingRow(title: project.archived ? "Archived" : "Archive", detail: "Out of the sidebar, and its scheduled chats don't start. Everything in it is kept.") {
                    Button(project.archived ? "Unarchive" : "Archive") { let to = !project.archived; finish(); model.setArchived(id, to) }.buttonStyle(QuietButtonStyle())
                }
                RowLine()
                SettingRow(title: "Delete", detail: "Its instructions, notes and files go to the Trash. Its conversations stay.") {
                    Button("Delete…", role: .destructive) { finish(); DispatchQueue.main.async { ProjectDesk.shared.deleting = id } }.buttonStyle(QuietButtonStyle())
                }
            }
        }
    }
}

/// What the main window asks or shows about projects, over whatever is open.
struct ProjectSheets: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var desk = ProjectDesk.shared

    func body(content: Content) -> some View {
        let deleting = model.project(desk.deleting), moving = desk.moving, leaving = desk.leaving
        content
            .sheet(item: $desk.making) { NewProjectSheet(draft: $0).modifier(LanesLook(window: false)).environment(model) }
            .sheet(item: Binding(get: { desk.settings.map(IdentifiedUUID.init) }, set: { desk.settings = $0?.id })) { ProjectSettingsSheet(id: $0.id).modifier(LanesLook(window: false)).environment(model) }
            .alert("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { desk.deleting != nil }, set: { if !$0 { desk.deleting = nil } }), presenting: deleting) { project in
                if model.deleteBlocker(project) == nil { Button("Delete Project", role: .destructive) { model.deleteProject(project.id) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text(model.deleteBlocker($0) ?? model.whatGoes($0)) }
            .alert("Remove “\(leaving?.title ?? "")” from Lanes?", isPresented: Binding(get: { desk.leaving != nil }, set: { if !$0 { desk.leaving = nil } }), presenting: leaving) { one in
                if one.answer.hasWork {
                    Button("Remove, and Keep the Copy") { model.removeFromList(one.id) }
                    Button("Remove Both", role: .destructive) { Task { await model.removeWithCopy(one) } }
                } else {
                    Button("Remove Both") { Task { await model.removeWithCopy(one) } }
                    Button("Remove, and Keep the Copy") { model.removeFromList(one.id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.answer.words) }
            .alert("Move “\(moving.map { model.title(of: $0.chat) } ?? "")” to “\(moving.flatMap { model.project($0.project)?.name } ?? "")”?", isPresented: Binding(get: { desk.moving != nil }, set: { if !$0 { desk.moving = nil } }), presenting: moving) { move in
                Button("Move") { model.move(move.chat, to: move.project) }
                Button("Move and Restart") { model.move(move.chat, to: move.project, restarting: true) }
                Button("Cancel", role: .cancel) {}
            } message: { move in
                Text(model.record(move.chat).map(model.whenItHears) ?? "" + " Restart it to have that now: it picks up where it is, and stops what it's doing.")
            }
    }
}
