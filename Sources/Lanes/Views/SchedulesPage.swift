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
                VStack(spacing: 2) { ForEach(model.schedules) { schedule in row(schedule) } }
            }
            .modifier(PageColumn())
        }
        .background(Theme.canvas)
        .sheet(item: $editing) { ScheduleSheet(schedule: $0) }
    }

    private var blank: Schedule? {
        guard let account = model.accounts.first(where: { model.status($0.id).auth?.loggedIn == true }) ?? model.accounts.first else { return nil }
        let recent = model.recentFolders(for: .claude, limit: 1).first
        return Schedule(accountId: recent?.account.id ?? account.id, folder: recent?.folder.path ?? model.paths.home.path, message: "")
    }

    private func row(_ schedule: Schedule) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(schedule.message).font(.system(size: 13.5)).foregroundStyle(Theme.ink).lineLimit(1)
                HStack(spacing: 6) {
                    AccountDot(color: model.account(schedule.accountId)?.color ?? .graphite, size: 7)
                    Text("\(schedule.words()) · \(URL(fileURLWithPath: schedule.folder).folderName)")
                }
                .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
            }
            Spacer(minLength: 8)
            Toggle(isOn: Binding(get: { schedule.isOn }, set: { var s = schedule; s.isOn = $0; if $0 { s.lastRun = Date() }; model.setSchedule(s) })) { EmptyView() }
                .toggleStyle(QuietToggleStyle()).fixedSize().accessibilityLabel("On")
            Menu {
                Button("Run Now") { model.runSchedule(schedule) }
                Button("Edit…") { editing = schedule }
                Divider()
                Button("Delete", role: .destructive) { model.removeSchedule(schedule.id) }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.button).buttonStyle(PaneButtonStyle()).menuIndicator(.hidden).fixedSize().help("Run, edit or delete").accessibilityLabel("More")
        }
        .padding(.vertical, 11)
        .opacity(schedule.isOn ? 1 : 0.55)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture { editing = schedule }
    }
}

private struct ScheduleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var schedule: Schedule
    @State private var height: CGFloat = 70

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Scheduled session").font(Theme.title(17)).foregroundStyle(Theme.ink)
            MessageField(text: $schedule.message, height: $height, placeholder: "What should Claude do?", onSend: {}, onFiles: { _ in })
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
            HStack(spacing: 10) {
                QuietPicker(name: "Account", chosen: model.displayName(schedule.accountId), selection: $schedule.accountId) {
                    ForEach(model.accounts) { Text(model.displayName($0)).tag($0.id) }
                }
                .fixedSize()
                Button { chooseFolder() } label: { Label(URL(fileURLWithPath: schedule.folder).folderName, systemImage: "folder") }.buttonStyle(QuietButtonStyle())
                if Worktree.isPossible(in: URL(fileURLWithPath: schedule.folder)) { Toggle("In its own copy", isOn: $schedule.ownCopy).font(.system(size: 13)) }
            }
            Text("Claude may stop to ask for permission. Lanes tells you when it does.").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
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
