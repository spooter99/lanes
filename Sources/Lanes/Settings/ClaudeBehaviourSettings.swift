import SwiftUI
import LanesCore

/// Settings: Which model, how hard it thinks, and how it answers.
struct ClaudeBehaviourSettings: View {
    @Environment(AppModel.self) private var model
    @State private var setups: [UUID: ClaudeSetup]?
    @State private var styles: [ClaudeFile] = []
    /// What's being typed for a value that isn't in a list.
    @State private var typing: Typing?
    @State private var typed = ""
    @State private var askingNever = false

    private enum Typing: Hashable { case model, language }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ClaudeScopePicker()
            ClaudeChangesNote()
        }
        VStack(alignment: .leading, spacing: 24) {
            if let setups {
                let accounts = model.claudeAccount.map { [$0] } ?? model.accounts
                let standing = ClaudeStanding(model: model, scope: model.claudeAccount?.id, files: accounts.compactMap { account in setups[account.id].map { (account, $0.says) } })
                warnings(accounts, setups)
                thinking(standing)
                answers(standing)
                starting(standing)
                long(standing)
                git(standing)
                terminal(standing)
            }
        }
        .reads(model.claudeAccount?.id) { await read() }
        .onChange(of: model.claudeAccount?.id) { (typing, typed, askingNever) = (nil, "", false) }
    }

    private func read() async {
        var out: [UUID: ClaudeSetup] = [:], found: [ClaudeFile] = []
        for account in model.accounts {
            out[account.id] = await model.readClaudeSetup(account)
            let folder = model.claudeFolder(account)
            if model.claudeAccount?.id == nil || model.claudeAccount?.id == account.id { found += await Task.detached { ClaudeFile.list(.style, in: folder) }.value }
        }
        var names = Set<String>()
        (setups, styles) = (out, found.filter { names.insert($0.name).inserted })
    }

    @ViewBuilder private func warnings(_ accounts: [Account], _ setups: [UUID: ClaudeSetup]) -> some View {
        ForEach(accounts) { account in
            if let setup = setups[account.id] {
                let name = Redaction.text(model.displayName(account))
                if setup.unreadable {
                    Notice(kind: .warning, text: "The settings.json of \(name) can't be read: it isn't valid JSON. What it says isn't shown here, and Claude Code can't use it either.")
                }
                let decided = setup.variables.compactMap { variable in ClaudeSetup.deciding[variable].map { "\(variable) decides \($0)" } }
                if !decided.isEmpty {
                    Notice(kind: .info, text: "In \(name), \(decided.joined(separator: ", and ")), whatever's chosen here. It's set in the account's settings or your shell.")
                }
            }
        }
    }

    // MARK: Model

    private func thinking(_ standing: ClaudeStanding) -> some View {
        PageSection(title: "Model") {
            RowGroup {
                ClaudeChoiceRow(standing: standing, title: "Model", detail: "For new conversations. Under the writing box you can change it for one.", key: \.model,
                                options: (ClaudeFamily.all + [.planner]).map { .init(value: $0.id, name: $0.name, what: $0.what) },
                                usual: "Your plan's usual", name: ClaudeFamily.name(of:), another: ("Another model…", { type(.model) }))
                if typing == .model { typingRow("claude-opus-5-5", "A model's full name") { standing.set(\.model, $0) } }
                RowLine()
                ClaudeChoiceRow(standing: standing, title: "How hard it thinks", detail: "More takes longer and uses more of your limits.", key: \.effort,
                                options: [.init(value: .low, name: "Low", what: "Quick answers"), .init(value: .medium, name: "Medium", what: "Day-to-day work"),
                                          .init(value: .high, name: "High", what: "When the details matter"), .init(value: .xhigh, name: "Extra high", what: "Thinks longer, uses more")],
                                usual: "The model decides")
                RowLine()
                ClaudeSwitchRow(standing: standing, title: "Think before answering", detail: "Only older models can do without. Opus, Sonnet and Haiku from 5.5 on, and Fable, always think.", item: .thinking)
                RowLine()
                ClaudeSwitchRow(standing: standing, title: "Fast mode", detail: "Up to 2.5 times quicker with Opus 5.5 and Fable. It's paid from usage credits, not from your plan.", item: .fastMode)
            }
        }
    }

    private func type(_ what: Typing) { (typing, typed) = (typing == what ? nil : what, "") }

    private func typingRow(_ example: String, _ words: String, set: @escaping (String) -> Void) -> some View {
        let value = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let take = {
            guard !value.isEmpty else { return }
            set(value)
            typing = nil
        }
        return HStack(spacing: 6) {
            TextField("", text: $typed).prompt(example, shown: typed.isEmpty).quietField().accessibilityLabel(words).onSubmit(take)
            Button("Cancel") { typing = nil }.buttonStyle(QuietButtonStyle())
            Button("Use it", action: take).buttonStyle(QuietButtonStyle()).disabled(value.isEmpty)
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
    }

    // MARK: Answers

    private static let builtInStyles: [ClaudeChoiceRow<String>.Option] = [
        .init(value: "default", name: "Default", what: "As Claude Code usually answers"), .init(value: "Concise", name: "Concise", what: "The result first, and little else"),
        .init(value: "Proactive", name: "Proactive", what: "Starts right away, asks about less"), .init(value: "Explanatory", name: "Explanatory", what: "Says why it did what it did"),
        .init(value: "Learning", name: "Learning", what: "Leaves some of the code for you to write")]

    private static let languages: [(String, String)] = [
        ("arabic", "العربية"), ("chinese", "中文"), ("english", "English"), ("french", "Français"), ("german", "Deutsch"), ("hindi", "हिन्दी"), ("italian", "Italiano"),
        ("japanese", "日本語"), ("korean", "한국어"), ("portuguese", "Português"), ("russian", "Русский"), ("spanish", "Español"), ("turkish", "Türkçe")]

    private func answers(_ standing: ClaudeStanding) -> some View {
        PageSection(title: "Answers") {
            RowGroup {
                ClaudeChoiceRow(standing: standing, title: "Style", detail: "How Claude talks to you. Your own output styles are listed too.", key: \.outputStyle,
                                options: Self.builtInStyles + styles.map { .init(value: $0.name, name: $0.name, what: $0.what.isEmpty ? "Your own" : $0.what) }, usual: "Default", name: { $0 })
                RowLine()
                ClaudeChoiceRow(standing: standing, title: "Language", detail: "For Claude's answers, and conversations' names.", key: \.language,
                                options: Self.languages.map { .init(value: $0.0, name: $0.1, what: $0.0 == "english" ? nil : $0.0.capitalized) },
                                usual: "The one you write in", name: { $0.capitalizedFirst }, another: ("Another language…", { type(.language) }))
                if typing == .language { typingRow("dutch", "A language") { standing.set(\.language, $0.lowercased()) } }
            }
        }
    }

    // MARK: New conversations

    private func starting(_ standing: ClaudeStanding) -> some View {
        PageSection(title: "New conversations", detail: "One you pick up again keeps its own model and mode.") {
            RowGroup {
                ClaudeChoiceRow(standing: standing, title: "Begin in", detail: "How much Claude does without asking. Shift-Tab changes it as you go.", key: \.startMode,
                                options: [PermissionMode.manual, .acceptEdits, .plan, .auto, .bypass].map { .init(value: $0, name: $0.title, what: $0.what) },
                                name: \.title, allows: { mode in
                                    askingNever = mode == .bypass
                                    return mode != .bypass
                                })
                if askingNever { neverAsk(standing) }
                RowLine()
                remote(standing)
                if let account = model.claudeAccount {
                    RowLine()
                    SwitchRow(title: "Claude can use Chrome",
                              detail: account.browser.supportsClaudeInChrome ? "Through the Claude extension in \(Redaction.text(account.browser.displayName))." : "This account opens in a browser it doesn't work in. Choose Chrome, or one like it, on the account's page.",
                              isOn: Binding(get: { account.browserControl }, set: { on in
                                  var updated = account
                                  updated.browserControl = on
                                  model.updateAccount(updated)
                              }))
                        .disabled(!account.browser.supportsClaudeInChrome)
                }
                RowLine()
                ClaudeChoiceRow(standing: standing, title: "A copy of the project begins from", detail: "When you give a conversation its own copy.", key: \.copyFrom,
                                options: [.init(value: .fresh, name: "The main branch", what: "As it is on the server"), .init(value: .head, name: "What you have now", what: "With commits you haven't pushed")],
                                usual: "The main branch")
            }
        }
    }

    private func neverAsk(_ standing: ClaudeStanding) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Notice(kind: .warning, text: "Claude will change files, run commands and use your connections without asking you first, on this Mac and with what you're signed in to. Anthropic says to use this only where nothing can be harmed, like a virtual machine. Claude Code asks once more when it starts.")
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Button("Cancel") { askingNever = false }
                Button("Never ask, in new conversations", role: .destructive) {
                    askingNever = false
                    standing.set(\.startMode, .bypass)
                }
            }
            .buttonStyle(QuietButtonStyle(compact: true))
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
    }

    private func remote(_ standing: ClaudeStanding) -> some View {
        // Lanes' own: each session is started with Remote Control or without, so no file has a say.
        let here = model.claudeChoices(for: model.claudeAccount?.id).remoteControl, every = model.claudeAccount?.id == nil ? nil : model.preferences.claude.remoteControl
        let otherwise = every ?? true
        return SwitchRow(title: "Connect to claude.ai", detail: "Go on with them in the Claude app and at claude.ai/code, signed in to the same account. New session can say otherwise for one.",
                         isOn: Binding(get: { here ?? otherwise }, set: { on in standing.set(\.remoteControl, on == otherwise ? nil : on) }))
    }

    // MARK: Long conversations

    private func long(_ standing: ClaudeStanding) -> some View {
        PageSection(title: "Long conversations") {
            RowGroup {
                ClaudeSwitchRow(standing: standing, title: "Make room by itself", detail: "Claude sums up the beginning when a conversation gets full, and goes on.", item: .compaction)
                if standing.value(\.switches[.compaction]).now != false {
                    RowLine()
                    ClaudeChoiceRow(standing: standing, title: "When", detail: "Later remembers more word for word, and uses more of your limits with each message.", key: \.compactAt,
                                    options: [.init(value: 200_000, name: "Early", what: "At 200,000 tokens"), .init(value: 400_000, name: "Halfway", what: "At 400,000"),
                                              .init(value: 700_000, name: "Late", what: "At 700,000"), .init(value: 1_000_000, name: "When it's full", what: "At a million, or what the model holds")],
                                    name: { "At \($0.formatted()) tokens" })
                }
                RowLine()
                ClaudeSwitchRow(standing: standing, title: "Let changes be taken back", detail: "Claude Code keeps files as they were before each message, for /rewind.", item: .checkpoints)
                RowLine()
                ClaudeSwitchRow(standing: standing, title: "Go on after a limit", detail: "When a usage limit stops a conversation, it waits and goes on by itself once the limit starts again.", item: .carryOn)
            }
        }
    }

    // MARK: Git

    private func git(_ standing: ClaudeStanding) -> some View {
        PageSection(title: "Commits and pull requests") {
            RowGroup {
                ClaudeSwitchRow(standing: standing, title: "Claude's name on commits", detail: "“Co-Authored-By: Claude” at the end of those it makes.", item: .commitName)
                RowLine()
                ClaudeSwitchRow(standing: standing, title: "“Generated with Claude Code” on pull requests", item: .pullRequestName)
                RowLine()
                ClaudeSwitchRow(standing: standing, title: "A link to the conversation in both", detail: "From conversations connected to claude.ai.", item: .sessionLink)
            }
        }
    }

    // MARK: Terminal

    private func terminal(_ standing: ClaudeStanding) -> some View {
        PageSection(title: "In Claude Code's own terminal") {
            RowGroup {
                ClaudeSwitchRow(standing: standing, title: "Suggest what to say next", detail: "In grey, where you type.", item: .suggestions)
                RowLine()
                ClaudeSwitchRow(standing: standing, title: "Say where you were", detail: "One line, when you come back after a few minutes.", item: .recap)
            }
        }
    }
}
