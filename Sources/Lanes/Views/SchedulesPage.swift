import SwiftUI
import AppKit
import LanesCore

/// Sessions that start by themselves: "Every weekday at 9, in this folder, with this message."
struct SchedulesPage: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Schedule?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Scheduled").font(Theme.pageTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                        Text("Lanes starts these by itself while it's open and the Mac is awake. A time missed by more than two hours waits for the next one.")
                            .font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineSpacing(2)
                    }
                    Spacer(minLength: 16)
                    Button("New") { editing = blank }.buttonStyle(PrimaryButtonStyle()).disabled(blank == nil)
                }
                if model.schedules.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Nothing scheduled yet. Begin with one of these, or your own:").font(.system(size: 13)).foregroundStyle(Theme.inkTertiary)
                        FlowRow(spacing: 8) {
                            ForEach(["Review yesterday's commits", "Update the dependencies and run the tests"], id: \.self) { idea in
                                Button(idea) { if var new = blank { new.message = idea; editing = new } }.buttonStyle(ChipStyle()).disabled(blank == nil)
                            }
                        }
                    }
                }
                VStack(spacing: 2) { ForEach(model.schedules) { schedule in ScheduleLine(schedule: schedule, last: schedule.id == model.schedules.last?.id) { editing = schedule } } }
            }
            .modifier(PageColumn())
        }
        .background(Theme.canvas)
        .sheet(item: $editing) { ScheduleSheet(schedule: $0) }
    }

    private var blank: Schedule? {
        let recent = model.recentFolders(for: .claude, limit: 1).first
        guard let who = recent?.account.id ?? (model.signedInAccounts.first ?? model.accounts.first)?.id ?? model.makersShown.first?.lane else { return nil }
        let folder = recent?.folder.path ?? model.records.max { $0.lastStartedAt < $1.lastStartedAt }.map { model.projectFolder($0.folder) }
        return Schedule(accountId: who, folder: folder ?? model.paths.home.path, message: "")
    }
}

/// A scheduled session: what it does, when and where, its switch, and what can be done with it.
struct ScheduleLine: View {
    @Environment(AppModel.self) private var model
    let schedule: Schedule
    /// On the project's own list, which needn't say which project it is.
    var inProject = false
    var last = false
    let edit: () -> Void

    var body: some View {
        let project = model.project(schedule.project)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(schedule.message).font(.system(size: inProject ? 13 : 13.5)).foregroundStyle(Theme.ink).lineLimit(inProject ? 2 : 1)
                HStack(spacing: 6) {
                    if inProject { EmptyView() } else if let project { ProjectGlyph(project, size: 10) } else if let whose = model.whose(lane: schedule.accountId) { WhoseSign(whose: whose) } else { AccountDot(color: .graphite, size: 7) }
                    Text(inProject ? schedule.words() : "\(schedule.words()) · \(project?.name ?? URL(fileURLWithPath: schedule.folder).folderName)").lineLimit(1)
                }
                .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
            }
            Spacer(minLength: 8)
            Toggle(isOn: Binding(get: { schedule.isOn }, set: { var s = schedule; s.isOn = $0; if $0 { s.lastRun = Date() }; model.setSchedule(s) })) { EmptyView() }
                .toggleStyle(QuietToggleStyle()).fixedSize().accessibilityLabel("On")
            Menu {
                Button("Run Now") { model.runSchedule(schedule) }
                Button("Edit…", action: edit)
                Divider()
                Button("Delete", role: .destructive) { model.removeSchedule(schedule.id) }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.button).buttonStyle(PaneButtonStyle()).menuIndicator(.hidden).fixedSize().help("Run, edit or delete").accessibilityLabel("More")
        }
        .padding(.vertical, 11)
        .opacity(schedule.isOn ? 1 : 0.55)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.line).frame(height: 1) } }
        .contentShape(Rectangle())
        .onTapGesture(perform: edit)
    }
}

struct ScheduleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var schedule: Schedule
    @State private var height: CGFloat = 70

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(schedule.project == nil ? "Scheduled session" : "Scheduled chat").font(Theme.title(17)).foregroundStyle(Theme.ink)
            MessageField(text: $schedule.message, height: $height, placeholder: schedule.project == nil ? "What should \(schedule.maker.name) do?" : "What should the chat do?", onSend: {}, onFiles: { _ in })
                .frame(height: max(70, height)).padding(12).background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            HStack(spacing: 6) {
                ForEach(1...7, id: \.self) { day in
                    let on = schedule.days.contains(day)
                    Button(Calendar.current.veryShortWeekdaySymbols[day - 1]) { if on { schedule.days.remove(day) } else { schedule.days.insert(day) } }
                        .buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).frame(width: 30, height: 30)
                        .foregroundStyle(on ? AnyShapeStyle(Theme.canvas) : AnyShapeStyle(Theme.inkSecondary))
                        .background(on ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.hover), in: Circle())
                        .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1]).accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer()
                DatePicker("Time", selection: Binding(get: { Calendar.current.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: Date()) ?? Date() },
                                                      set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); schedule.hour = c.hour ?? 9; schedule.minute = c.minute ?? 0 }),
                           displayedComponents: .hourAndMinute).labelsHidden()
            }
            if let project = model.project(schedule.project) {
                // Its usual agent, in its own folder: that's the project's to say.
                HStack(spacing: 8) {
                    ProjectGlyph(project, size: 12)
                    Text("A chat in “\(project.name)”, with \(AgentButton.name(project.worker, model, project))").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    if Worktree.isPossible(in: model.folder(of: project)) { Toggle("In its own copy", isOn: $schedule.ownCopy).font(.system(size: 13)) }
                }
            } else {
                HStack(spacing: 10) {
                    QuietPicker(name: "Who does it", chosen: model.displayName(schedule.accountId), selection: $schedule.accountId) {
                        ForEach(model.accounts) { Text(model.displayName($0)).tag($0.id) }
                        if !model.makersShown.isEmpty { Divider() }
                        ForEach(model.makersShown) { maker in if let lane = maker.lane { Text(maker.name).tag(lane) } }
                    }
                    .fixedSize()
                    Button { chooseFolder() } label: { Label(URL(fileURLWithPath: schedule.folder).folderName, systemImage: "folder") }.buttonStyle(QuietButtonStyle())
                    // Claude Code makes that copy itself.
                    if schedule.maker == .claude, Worktree.isPossible(in: URL(fileURLWithPath: schedule.folder)) { Toggle("In its own copy", isOn: $schedule.ownCopy).font(.system(size: 13)) }
                }
            }
            Text("\(schedule.project == nil ? schedule.maker.name : "It") may stop to ask for permission. Lanes tells you when it does.").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Save") { schedule.lastRun = Date(); model.setSchedule(schedule); dismiss() }.buttonStyle(PrimaryButtonStyle())
                    .disabled(schedule.days.isEmpty || schedule.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).frame(width: 500).background(Theme.canvas)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { schedule.folder = url.path }
    }
}
