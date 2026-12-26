import SwiftUI
import LanesCore

/// Settings: how conversations show, how long they stay, and searching in them.
struct ConversationSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        RowGroup {
            SwitchRow(.asChat, isOn: model.binding(\.openAsChat))
            RowLine()
            SettingRow(.chatDetail, detail: detailNote) {
                QuietSwitch(choices: [(.summary, "Summary"), (.normal, "Normal"), (.verbose, "Everything")], selection: model.binding(\.chatDetail))
            }
        }
        RowGroup {
            SettingRow(.sleepAfter) { choice(.sleepAfter, \.sleepAfterHours, [(4, "After 4 hours"), (12, "After 12 hours"), (24, "After a day"), (0, "Never")]) }
            RowLine()
            SettingRow(.keepFor) { choice(.keepFor, \.keepDays, [(30, "30 days"), (90, "90 days"), (365, "A year")]) }
        }
        RowGroup {
            SwitchRow(.searchInside, isOn: Binding(get: { model.preferences.searchInside }, set: { model.setSearchInside($0) }))
        }
        ProjectCopiesSettings()
    }

    private var detailNote: String {
        switch model.preferences.chatDetail {
        case .summary: "Only what's said, and what came out of it."
        case .normal: "What's said, and the steps taken, folded."
        case .verbose: "Every step open, with what it gave back."
        }
    }

    private func choice<T: Hashable>(_ setting: Setting, _ key: WritableKeyPath<Preferences, T>, _ options: [(T, String)]) -> some View {
        let now = model.preferences[keyPath: key]
        return QuietPicker(name: setting.title, chosen: options.first { $0.0 == now }?.1 ?? "\(now)", selection: model.binding(key)) {
            ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
        }
        .fixedSize()
    }
}
