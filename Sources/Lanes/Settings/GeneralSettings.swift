import SwiftUI
import AppKit
import LanesCore

/// Settings: how Lanes starts and stops, and the Claude Code it runs.
struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var openAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RowGroup {
                SwitchRow(.openAtLogin, isOn: Binding(get: { openAtLogin }, set: setOpenAtLogin))
                RowLine()
                SwitchRow(.pickUp, isOn: model.binding(\.resumeSessionsOnLaunch))
                RowLine()
                SwitchRow(.keepAwake, isOn: model.binding(\.keepAwake))
                RowLine()
                SwitchRow(.keepRunning, isOn: model.binding(\.keepSessions))
            }
            if let loginError { Notice(kind: .error, text: "macOS didn't change it: \(loginError)") }
        }
        PageSection(title: "Claude Code", detail: "Anthropic's own program, unchanged. Every conversation with Claude runs in it.") {
            RowGroup {
                claude
                RowLine()
                SettingRow(.claudePlace, detail: model.preferences.claudePathOverride == nil ? "Lanes finds it by itself." : "You chose this one.") {
                    HStack(spacing: 6) {
                        if model.preferences.claudePathOverride != nil {
                            Button("Find it for me") {
                                model.updatePreferences { $0.claudePathOverride = nil }
                                look()
                            }
                        }
                        Button("Look again", action: look)
                        Button("Choose…", action: choose)
                    }
                    .buttonStyle(QuietButtonStyle(compact: true)).disabled(model.claude == nil)
                }
            }
        }
        PageSection(title: "About") {
            RowGroup {
                SettingRow(.lanes, detail: "Version \(model.appVersion)\(model.paths.isPreview ? ", a preview" : "")") {
                    Button("What's new") { NSWorkspace.shared.open(AppModel.page("CHANGELOG.md")) }.buttonStyle(QuietButtonStyle(compact: true)).help("Opens the list of changes on GitHub")
                }
            }
        }
    }

    @ViewBuilder private var claude: some View {
        switch model.claude {
        case .found(let install):
            SettingRow(.claudeCode, detail: "Version \(install.version.description), at \(model.paths.displayPath(install.path))") {
                Button("Update…") { model.runInstaller(update: true) }.buttonStyle(QuietButtonStyle(compact: true))
                    .help("Has Claude Code look for a newer version, in a terminal")
            }
        case .tooOld(let install):
            SettingRow(.claudeCode, detail: "Version \(install.version.description) is too old. Lanes needs \(ClaudeVersion.minimumSupported.description) or later.") {
                Button("Update…") { model.runInstaller(update: true) }.buttonStyle(PrimaryButtonStyle())
            }
        case .notFound:
            SettingRow(.claudeCode, detail: "Lanes can't find it on this Mac.") {
                Button("Install…") { model.runInstaller(update: false) }.buttonStyle(PrimaryButtonStyle())
            }
        case nil:
            SettingRow(.claudeCode, detail: "Looking for it…") { Spinner(quiet: true) }
        }
    }

    private func look() { Task { await model.locateClaude() } }

    private func setOpenAtLogin(_ on: Bool) {
        do {
            try LoginItem.set(on)
            openAtLogin = on
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.message = "Choose the claude program"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.updatePreferences { $0.claudePathOverride = url.path }
        look()
    }
}

extension AppModel {
    /// One of Lanes' own pages on GitHub.
    static func page(_ path: String) -> URL { URL(string: "https://github.com/\(repository)/blob/main/\(path)")! }
}
