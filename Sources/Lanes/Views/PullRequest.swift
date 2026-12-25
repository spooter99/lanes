import SwiftUI
import AppKit
import LanesCore

/// The session's pull request on its bar: its number and how its review stands. A click opens its
/// page; the arrow beside it (or a right click) has its checks and the rest.
struct PullRequestButton: View {
    @Environment(AppModel.self) private var model
    let pull: SessionReport.PullRequest
    let sessionId: UUID
    let compact: Bool
    /// Its review in words, not only by its icon.
    let words: Bool
    @State private var bar = BarState.shared

    private var showsCard: Bool { bar.checks == sessionId }

    var body: some View {
        HStack(spacing: 0) {
            Button { if let url = pull.url { model.openChatLink(url, from: sessionId) } } label: {
                HStack(spacing: 5) {
                    Image(systemName: pull.review == "approved" ? "checkmark.circle" : "arrow.triangle.pull").font(.system(size: 11.5))
                    Text(pull.label).monospacedDigit()
                    if words, let review = pull.reviewLabel { Text(review) }
                }
                .font(.system(size: 12)).lineLimit(1).fixedSize()
                .foregroundStyle(pull.review == "changes_requested" ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary))
            }
            .disabled(pull.url == nil)
            .help("Open \(pull.noun.lowercased()) \(pull.label)\(pull.reviewLabel.map { ": " + $0 } ?? "")")
            .accessibilityLabel("\(pull.noun) \(pull.number)\(pull.reviewLabel.map { ", " + $0 } ?? "")")
            if pull.url != nil, !compact {
                Button { bar.checks = showsCard ? nil : sessionId } label: { Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)) }
                    .buttonStyle(BarButtonStyle(on: showsCard, size: CGSize(width: 18, height: 28)))
                    .help("Its checks").accessibilityLabel("Checks of the \(pull.noun.lowercased())")
            }
        }
        .contextMenu {
            if let url = pull.url {
                Button("Open") { model.openChatLink(url, from: sessionId) }
                Button("Copy Link") { url.copyLink() }
                Button("Checks…") { bar.checks = sessionId }
            }
        }
        .popover(isPresented: Binding(get: { showsCard }, set: { if !$0, showsCard { bar.checks = nil } }), arrowEdge: .bottom) {
            PullRequestCard(pull: pull, sessionId: sessionId) { bar.checks = nil }.environment(model)
        }
    }
}

extension URL {
    @MainActor func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(absoluteString, forType: .string)
    }
}

/// What the arrow beside a pull request opens.
struct PullRequestCard: View {
    @Environment(AppModel.self) private var model
    let pull: SessionReport.PullRequest
    let sessionId: UUID
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(pull.noun) \(pull.label)").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                // Claude Code only reports the ones that are open.
                Text([pull.reviewLabel ?? "Open", model.reports[sessionId]?.repository].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.middle)
            }
            PullRequestChecksList(pull: pull, sessionId: sessionId, onAsked: onClose)
            if let url = pull.url {
                HStack(spacing: 8) {
                    Button("Open") { model.openChatLink(url, from: sessionId); onClose() }
                    CopyButton(text: url.absoluteString, label: "Copy link")
                }
                .buttonStyle(QuietButtonStyle(compact: true))
            }
        }
        .cardInPopover(width: 300)
    }
}

/// The pull request's checks, asked for while this shows and at most once a minute; nothing at all
/// when GitHub's `gh` isn't on this Mac.
struct PullRequestChecksList: View {
    @Environment(AppModel.self) private var model
    let pull: SessionReport.PullRequest
    let sessionId: UUID
    /// Every check, or only those that failed or still run.
    var all = true
    /// Claude's message is ready in the box.
    let onAsked: () -> Void
    @State private var watch = ChecksWatch.shared
    private let most = 8

    var body: some View {
        Group {
            if let url = pull.url, !pull.isMergeRequest, watch.isPossible != false {
                switch watch.answers[url]?.result {
                case nil:
                    HStack(spacing: 7) { Spinner(size: 10, quiet: true); Text("Looking at its checks") }
                case .success(let checks)?: list(checks)
                case .failure(.noChecks)?: Text("It has no checks.")
                case .failure(.signedOut)?: Text("To see its checks here, sign in with gh auth login in a terminal.")
                case .failure(.other(let what))?: Text("GitHub didn't say how its checks stand: \(what)")
                }
            }
        }
        .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(4)
        .task(id: pull.url) {
            guard let url = pull.url, !pull.isMergeRequest else { return }
            while !Task.isCancelled {
                await watch.look(at: url, folder: model.folder(of: sessionId), environment: model.shellEnvironment ?? ProcessInfo.processInfo.environment)
                guard case .success(let checks)? = watch.answers[url]?.result, checks.isRunning else { return }
                try? await Task.sleep(nanoseconds: 61_000_000_000)
            }
        }
    }

    private func list(_ checks: PullRequestChecks) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(checks.summary).foregroundStyle(checks.failed.isEmpty ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.ink))
            let listed = all ? checks.checks : checks.checks.filter { [.failed, .running].contains($0.state) }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(listed.prefix(most)) { CheckRow(check: $0, sessionId: sessionId) }
                if listed.count > most { Text("and \(listed.count - most) more").foregroundStyle(Theme.inkTertiary).padding(.leading, 21).frame(height: 24) }
            }
            if !checks.failed.isEmpty, model.canChat(sessionId) {
                Button("Ask Claude to fix the failing checks") {
                    model.write(checks.askToFix(pull), to: sessionId)
                    onAsked()
                }
                .buttonStyle(QuietButtonStyle(compact: true)).help("Writes the message for you to look over and send")
            }
        }
    }

    private struct CheckRow: View {
        @Environment(AppModel.self) private var model
        let check: PullRequestChecks.Check
        let sessionId: UUID
        @State private var hovering = false

        var body: some View {
            Button { if let link = check.link { model.openChatLink(link, from: sessionId) } } label: {
                HStack(spacing: 7) {
                    mark.frame(width: 14)
                    Text(check.name).foregroundStyle(hovering && check.link != nil ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .frame(height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(check.link == nil).onHover { hovering = $0 }
            .help([check.workflow, check.name].compactMap { $0 }.joined(separator: " / ")).accessibilityValue(words)
        }

        private var words: String { switch check.state { case .passed: "Passed"; case .failed: "Failed"; case .running: "Running"; case .skipped: "Skipped" } }

        @ViewBuilder private var mark: some View {
            switch check.state {
            case .passed: Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.good)
            case .failed: Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.danger)
            case .running: Circle().strokeBorder(Theme.caution, lineWidth: 1.5).frame(width: 9, height: 9)
            case .skipped: Image(systemName: "minus").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.inkTertiary)
            }
        }
    }
}

/// What GitHub last said about each pull request's checks.
@MainActor
@Observable
final class ChecksWatch {
    static let shared = ChecksWatch()
    struct Answer { let at: Date; let result: Result<PullRequestChecks, PullRequestChecks.Trouble> }
    private(set) var answers: [URL: Answer] = [:]
    /// Whether `gh` is here; nil until something asks.
    private(set) var isPossible: Bool?
    @ObservationIgnored private var asking: Set<URL> = []

    /// Asks `gh`, unless it was asked less than a minute ago.
    func look(at url: URL, folder: URL?, environment: [String: String]) async {
        if let known = answers[url], Date().timeIntervalSince(known.at) < 60 { return }
        guard !asking.contains(url) else { return }
        guard let program = Self.gh(in: environment["PATH"] ?? "") else { isPossible = false; return }
        isPossible = true
        asking.insert(url)
        defer { asking.remove(url) }
        var environment = environment
        // Never a question: nobody would see it.
        environment["GH_PROMPT_DISABLED"] = "1"
        environment["GH_NO_UPDATE_NOTIFIER"] = "1"
        environment["NO_COLOR"] = "1"
        let there = folder.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        switch await ProcessRunner.run(program, PullRequestChecks.arguments(url), environment: environment, currentDirectory: there, timeout: 20) {
        case .success(let output):
            answers[url] = Answer(at: Date(), result: output.timedOut ? .failure(.other("It took too long.")) : PullRequestChecks.read(stdout: output.stdout, stderr: output.stderrText, exitCode: output.exitCode))
        case .failure(let error): answers[url] = Answer(at: Date(), result: .failure(.other(error.localizedDescription)))
        }
    }

    private static func gh(in path: String) -> String? {
        path.split(separator: ":").map { $0 + "/gh" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

extension AppModel {
    /// Puts a message in a conversation's box, after what's there, for the person to look over and send.
    func write(_ message: String, to id: UUID) {
        if !showsChat(id) { toggleChat(id) }
        let chat = chat(id)
        chat.terminalShown = false
        chat.draft = chat.draft.isEmpty ? message : chat.draft + "\n\n" + message
        chat.focusRequests += 1
    }
}

extension View {
    /// A small card that hangs from a bar.
    func cardInPopover(width: CGFloat) -> some View {
        padding(16).frame(width: width, alignment: .leading)
            // Past its edges, so the arrow matches.
            .background(Rectangle().fill(Theme.surface).padding(-40))
    }
}
