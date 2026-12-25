import SwiftUI
import LanesCore

/// Settings: the terminal under every chat, and the person's own.
struct TerminalSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        RowGroup {
            SettingRow(.terminalSize) { SizeStepper(name: "text", size: model.binding(\.terminalFontSize), range: 9...24, usual: Preferences().terminalFontSize) }
            RowLine()
            VStack(alignment: .leading, spacing: 4) {
                (Text("~/projects/shop").foregroundStyle(Theme.inkTertiary) + Text(" $ npm test").foregroundStyle(Theme.ink))
                (Text("✓ ").foregroundStyle(Theme.good) + Text("12 passed").foregroundStyle(Theme.ink))
            }
            .font(.system(size: model.preferences.terminalFontSize, design: .monospaced)).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .accessibilityElement(children: .ignore).accessibilityLabel("A sample of a terminal at this size")
        }
        RowGroup { SwitchRow(.optionAsMeta, isOn: model.binding(\.optionAsMeta)) }
    }
}
