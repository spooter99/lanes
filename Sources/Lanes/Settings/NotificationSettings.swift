import SwiftUI
import AppKit
import LanesCore

/// Settings: when Lanes tells you something while you're looking elsewhere.
struct NotificationSettings: View {
    @Environment(AppModel.self) private var model
    @State private var permission = Notifier.Permission.on

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch permission {
            case .on: EmptyView()
            case .off:
                note("bell.slash.fill", "macOS has notifications for Lanes turned off", "Nothing shows until you allow them there. The Dock and the menu bar still say how many need you.") {
                    Button("Open System Settings") { NSWorkspace.shared.open(Notifier.systemSettings) }
                }
            case .notAsked:
                note("bell.fill", "macOS asks before Lanes can notify you", "It would ask by itself the first time there's something to say.") {
                    Button("Allow…") { Task { await Notifier.shared.ask(); await look() } }
                }
            }
            RowGroup {
                SwitchRow(.whenWaiting, isOn: model.binding(\.notifyWaiting))
                RowLine()
                SwitchRow(.whenFinished, isOn: model.binding(\.notifyFinished))
                RowLine()
                SwitchRow(.sound, isOn: model.binding(\.notifySound))
            }
        }
        RowGroup { SwitchRow(.badge, isOn: model.binding(\.dockBadge)) }
            // It may have been changed in System Settings meanwhile.
            .task { await look() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await look() } }
    }

    private func look() async { permission = await Notifier.shared.permission() }

    private func note<Action: View>(_ symbol: String, _ title: String, _ detail: String, @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Theme.caution).padding(.leading, 14).accessibilityHidden(true)
            SettingRow(title: title, detail: detail, control: action).buttonStyle(QuietButtonStyle(compact: true))
        }
        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}
