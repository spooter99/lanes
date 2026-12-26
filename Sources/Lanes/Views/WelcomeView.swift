import SwiftUI
import LanesCore

/// The first page: getting started (Claude Code, then the first account), and later the accounts.
struct WelcomeView: View {
    let onAddAccount: () -> Void

    var body: some View {
        GeometryReader { geo in
            ScrollView { WelcomePage(onAddAccount: onAddAccount).frame(minHeight: geo.size.height, alignment: .top) }
        }
        .background(Theme.canvas)
    }
}

/// The page's content, separate from its scroll view so it can also be drawn to a picture.
struct WelcomePage: View {
    @Environment(AppModel.self) private var model
    let onAddAccount: () -> Void
    /// Who ~/.claude is signed in as (Lanes asks Claude Code when the page shows).
    @State private var terminalAccount: AuthStatus?
    @State private var checkedStandard = false
    /// Without Claude Code, and with another agent ready: how to get it shows once it's asked for.
    @State private var wantsClaude = false

    /// `terminalAccount` is for pictures; the page asks Claude Code itself.
    init(onAddAccount: @escaping () -> Void, terminalAccount: AuthStatus? = nil) {
        self.onAddAccount = onAddAccount
        _terminalAccount = State(initialValue: terminalAccount)
    }

    var body: some View {
        Group {
            if model.isNew { firstRun } else { accounts }
        }
        .task(id: model.claudePath) { await checkStandardFolder() }
    }

    private var claudeFound: Bool {
        if case .found = model.claude { return true }
        return false
    }

    /// The other makers' agents that can start at once.
    private var ready: [Maker] { Maker.others.filter { model.preferences[$0].on && model.crew.status($0).isReady } }

    /// Without Claude Code, the one the main button starts.
    private var starter: Maker? {
        switch model.claude {
        case .tooOld, .notFound: wantsClaude ? nil : ready.first
        case .found, nil: nil
        }
    }

    // MARK: First run

    /// What Lanes is, in a picture and a line, and the one thing to do next.
    private var firstRun: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 64)
            SideBySide(marks: !ready.isEmpty).padding(.bottom, 36)
            Text("Welcome to Lanes").font(Theme.greeting(32)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text(ready.isEmpty ? "All your Claude accounts, side by side in one window." : "All your agents, side by side in one window.")
                .font(.system(size: 15)).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center).padding(.top, 8)
            nextStep.padding(.top, 28)
            AgentOffers(first: true, leads: starter).padding(.top, 24)
            Spacer(minLength: 48)
            Text(claudeNote).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineSpacing(2)
                .multilineTextAlignment(.center).frame(maxWidth: 460).padding(.bottom, 28)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var nextStep: some View {
        switch model.claude {
        case nil:
            HStack(spacing: 8) {
                Spinner()
                Text("Looking for Claude Code on this Mac").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
            }
            .frame(height: 40)
        case .found:
            VStack(spacing: 12) {
                if let auth = terminalAccount, auth.isClaudeAISignIn {
                    Button("Continue\(auth.email.map { " as \(Redaction.text($0))" } ?? "")") {
                        model.addAccount(Account(name: "Main", color: .blue, folder: .standard))
                    }
                    .buttonStyle(PrimaryButtonStyle(large: true)).keyboardShortcut(.defaultAction)
                    Text("The account you already use in Terminal and the Claude app").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                    Button("Use another account", action: onAddAccount).buttonStyle(PaneButtonStyle()).padding(.top, 2)
                } else {
                    Button("Add your Claude account", action: onAddAccount)
                        .buttonStyle(PrimaryButtonStyle(large: true)).keyboardShortcut(.defaultAction)
                    Text("You sign in once, in your browser.").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                }
            }
        case .tooOld, .notFound:
            if let maker = starter {
                VStack(spacing: 12) {
                    Button("Start with \(maker.name)") { model.openNewSession(accountId: maker.lane) }
                        .buttonStyle(PrimaryButtonStyle(large: true)).keyboardShortcut(.defaultAction)
                    Text("It's on this Mac, signed in" + (model.crew.status(maker).check.plan.map { " with \($0)" } ?? "")).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                    Button("Use Claude here too") { withAnimation(.easeOut(duration: 0.15)) { wantsClaude = true } }.buttonStyle(PaneButtonStyle()).padding(.top, 2)
                }
            } else { claudeProblem(large: true).frame(maxWidth: 460) }
        }
    }

    private var claudeNote: String {
        if model.accounts.isEmpty, !claudeFound, !model.makersShown.isEmpty {
            return "Lanes runs each agent's own program, from its maker. It never sees your passwords or sign\u{2011}ins, and isn't made by any of these companies."
        }
        var runs = "Lanes runs Claude Code, Anthropic's own program"
        if case .found(let install) = model.claude { runs += " (you have version \(install.version.description))" }
        if !model.makersShown.isEmpty {
            return runs + ", and each other agent's own program from its maker. It never sees your passwords or sign\u{2011}ins. Lanes isn't made by any of these companies."
        }
        return runs + ". It never sees your password or sign\u{2011}in. Lanes isn't made by Anthropic."
    }

    // MARK: Claude Code

    /// Claude Code is missing or too old: one button that fixes it, or the command to run yourself.
    @ViewBuilder private func claudeProblem(large: Bool) -> some View {
        switch model.claude {
        case .tooOld(let install):
            problem("Claude Code needs an update", "You have \(install.version.description). Lanes works with \(ClaudeVersion.minimumSupported.description) or later.",
                    button: "Update Claude Code", command: ClaudeLocator.updateCommand, large: large) { model.runInstaller(update: true) }
        case .notFound:
            problem(ready.isEmpty ? "First, install Claude Code" : "Install Claude Code", ready.isEmpty ? "Anthropic's own program, which does the work here." : "Anthropic's own program. Claude works in it here.",
                    button: "Install Claude Code", command: ClaudeLocator.installCommand,
                    note: "Or with Homebrew: \(ClaudeLocator.homebrewCommand) (it won't update itself)", large: large) { model.runInstaller(update: false) }
        default:
            EmptyView()
        }
    }

    private func problem(_ title: String, _ detail: String, button: String, command: String, note: String? = nil, large: Bool, action: @escaping () -> Void) -> some View {
        VStack(alignment: large ? .center : .leading, spacing: 8) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
            Text(detail).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
            HStack(spacing: 8) {
                Button(button, action: action).buttonStyle(PrimaryButtonStyle(large: large))
                if !large { lookAgain }
            }
            .padding(.vertical, 8)
            Text("Or run this in Terminal:").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
            CommandBox(command: command)
            if let note { Text(note).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).textSelection(.enabled) }
            if large { lookAgain.padding(.top, 4) }
        }
        .multilineTextAlignment(large ? .center : .leading)
    }

    private var lookAgain: some View {
        Button("I have it, look again") { Task { await model.locateClaude() } }.buttonStyle(PaneButtonStyle())
    }

    // MARK: Later

    /// Every account; signed-out ones offer Sign In, and New Session is here once one is signed in.
    private var accounts: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 8) {
                Text("Accounts").font(Theme.pageTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if claudeFound || !model.accounts.isEmpty { Button(model.accounts.isEmpty ? "Add Claude account…" : "Add account…", action: onAddAccount).buttonStyle(QuietButtonStyle()) }
                if !model.signedInAccounts.isEmpty || Maker.others.contains(where: { model.makersShown.contains($0) && model.crew.status($0).isReady }) {
                    Button("New session") { model.openNewSession() }.buttonStyle(PrimaryButtonStyle())
                }
            }
            if !claudeFound, model.claude != nil, !model.accounts.isEmpty { claudeProblem(large: false) }
            VStack(spacing: 2) {
                ForEach(model.accounts) { AccountSummaryRow(account: $0) }
                ForEach(model.makersShown) { AgentSummaryRow(maker: $0) }
            }
            .padding(.horizontal, -12)
            AgentOffers()
            // Only other agents here: Claude is one more that can be added.
            if !claudeFound, model.claude != nil, model.accounts.isEmpty {
                Button { withAnimation(.easeOut(duration: 0.15)) { wantsClaude.toggle() } } label: {
                    HStack(spacing: 9) {
                        MakerMark(maker: .claude, size: 13)
                        Text("Use Claude here too")
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(wantsClaude ? 90 : 0)).accessibilityHidden(true)
                    }
                }
                .buttonStyle(ComposerButtonStyle()).padding(.leading, -7).padding(.top, -12)
                if wantsClaude { claudeProblem(large: false).transition(.opacity) }
            }
            Text(claudeNote).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineSpacing(2).padding(.top, 4)
        }
        .modifier(PageColumn())
    }

    private func checkStandardFolder() async {
        guard model.accounts.isEmpty, let claude = model.claudePath, !checkedStandard else { return }
        checkedStandard = true
        let probe = Account(name: "probe", color: .blue, folder: .standard)
        let result = await ProcessRunner.run(claude, ClaudeCommands.authStatus,
                                             environment: model.launchEnvironment(for: probe).variables, timeout: 20)
        if case .success(let output) = result { terminalAccount = try? AuthStatus.parse(output.stdout) }
    }
}

/// One account in a list: its dot and name, its plan and what's running, what's left of its
/// limit. Signed out, it offers Sign In right there.
private struct AccountSummaryRow: View {
    @Environment(AppModel.self) private var model
    let account: Account
    @State private var hovering = false

    var body: some View {
        let status = model.status(account.id)
        let summary = signInSummary(status)
        let signedOut = status.auth.map { !$0.loggedIn } ?? false
        let running = model.terminals.values.filter { $0.accountId == account.id && $0.kind == .claude && $0.isRunning }.count
        HStack(spacing: 12) {
            Button { model.openPage(.account(account.id)) } label: {
                HStack(spacing: 12) {
                    AccountDot(color: account.color, size: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.displayName(account)).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(running == 0 ? summary.text : "\(summary.text) · \(running) running").font(.system(size: 12))
                            .foregroundStyle(signedOut ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary)).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if !signedOut, let five = status.usage?.fiveHour {
                        let left = Int(max(0, min(100, 100 - five.usedPercent)).rounded())
                        Text(left == 0 ? "5-hour limit used up" : "\(left)% left").font(.system(size: 12)).monospacedDigit()
                            .foregroundStyle(left <= 10 ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.inkTertiary)).help("What's left of its 5-hour limit")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if signedOut {
                Button("Sign in…") {
                    model.openPage(.account(account.id))
                    model.pendingSignIn = account.id
                }
                .buttonStyle(QuietButtonStyle(compact: true))
                .disabled(model.claudePath == nil)
            }
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.inkTertiary)
        }
        .padding(.horizontal, 12).frame(height: 52)
        .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .onHover { hovering = $0 }
    }
}

/// What Lanes is, drawn small: three accounts' conversations beside each other, one of them at work.
private struct SideBySide: View {
    /// Three agents' rather than three accounts'.
    var marks = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            pane(.teal, .claude, asked: 46, lines: [92, 78, 58], step: 40)
            pane(.orange, .codex, asked: 62, lines: [84, 66], step: 52, working: true)
            pane(.purple, .google, asked: 38, lines: [90, 94, 70], step: 34)
        }
        .accessibilityHidden(true)
    }

    private func pane(_ color: AccountColor, _ maker: Maker, asked: CGFloat, lines: [CGFloat], step: CGFloat, working: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                if marks { MakerMark(maker: maker, size: 9) } else { AccountDot(color: color, size: 6) }
                bar(34, Theme.inkTertiary)
            }
            .padding(.bottom, 5)
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.selected).frame(width: asked, height: 13)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.bottom, 3)
            HStack(spacing: 4) {
                bar(14, Theme.inkSecondary)
                bar(step, Theme.selected)
            }
            ForEach(lines.indices, id: \.self) { bar(lines[$0], Theme.line) }
            if working { if marks { MakerPulse(maker: maker, size: 9).padding(.top, 2) } else { Spinner(size: 9).padding(.top, 2) } }
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(width: 118, height: 132, alignment: .topLeading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func bar(_ width: CGFloat, _ style: Theme.Adaptive) -> some View {
        Capsule().fill(style).frame(width: width, height: 4)
    }
}
