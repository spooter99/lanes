import SwiftUI
import LanesCore

extension StartChoices.Model {
    var title: String { rawValue.capitalized }
    var what: String {
        switch self {
        case .opus: "For most work, and hard work"
        case .sonnet: "For everyday tasks"
        case .haiku: "The quickest"
        case .fable: "For the hardest, longest jobs"
        }
    }

    /// "opus" as the menu says it; a full name ("claude-opus-5-5") as it is.
    static func name(_ setting: String) -> String { StartChoices.Model(rawValue: setting)?.title ?? setting }
}

extension StartChoices.Effort {
    var title: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .xhigh: "Extra high"
        case .max: "Max"
        }
    }

    var what: String {
        switch self {
        case .low: "Quick answers"
        case .medium: "Day-to-day work"
        case .high: "When the details matter"
        case .xhigh: "Thinks longer, uses more"
        case .max: "Hard problems"
        }
    }
}

/// How a new session works, for that session alone: the same places as under a conversation's box.
struct StartModeMenu: View {
    @Binding var mode: PermissionMode?
    /// What the settings say, when they do.
    let usual: PermissionMode?

    var body: some View {
        let shown = mode ?? usual
        ChoiceMenu(choice: $mode, all: [.manual, .acceptEdits, .plan, .auto], usual: usual?.title, title: \.title, what: \.what) {
            HStack(spacing: 5) {
                Image(systemName: shown?.symbol ?? "hand.raised").font(.system(size: 11))
                Text(shown?.title ?? "Mode")
            }
        }
        .help("How freely Claude acts\(shown.map { ". \($0.title): \($0.what)" } ?? "")").accessibilityLabel("Mode: \(shown?.title ?? "usual")")
    }
}

struct StartModelMenus: View {
    @Binding var choices: StartChoices
    let usual: UsualChoices

    var body: some View {
        let model = choices.model?.title ?? usual.model.map(StartChoices.Model.name), effort = (choices.effort ?? usual.effort)?.title
        ChoiceMenu(choice: $choices.model, all: StartChoices.Model.allCases, usual: usual.model.map(StartChoices.Model.name), title: \.title, what: \.what) { Text(model ?? "Model") }
            .help("The model for this session").accessibilityLabel("Model: \(model ?? "usual")")
        ChoiceMenu(choice: $choices.effort, all: StartChoices.Effort.allCases, usual: usual.effort?.title, title: \.title, what: \.what) { Text(effort ?? "Effort") }
            .help("How hard Claude thinks in this session. More takes longer and uses more.").accessibilityLabel("Effort: \(effort ?? "usual")")
    }
}

/// A choice for this session, or what's usual.
private struct ChoiceMenu<Value: Hashable, Label: View>: View {
    @Binding var choice: Value?
    let all: [Value]
    let usual: String?
    let title: KeyPath<Value, String>
    let what: KeyPath<Value, String>
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            Toggle(isOn: Binding(get: { choice == nil }, set: { _ in choice = nil })) {
                Text(usual.map { "Usual (\($0))" } ?? "Usual")
                Text("What your settings say")
            }
            Divider()
            ForEach(all, id: \.self) { one in
                Toggle(isOn: Binding(get: { choice == one }, set: { _ in choice = one })) {
                    Text(one[keyPath: title])
                    Text(one[keyPath: what])
                }
            }
            Divider()
            Text("For this session only")
        } label: { if choice == nil { label } else { label.foregroundStyle(Theme.ink) } }
        .modifier(QuietMenu())
    }
}

/// Where a new session works: in the folder as it is, or in a copy of its own.
struct StartCopyMenu: View {
    /// nil: in the folder itself.
    @Binding var copy: Worktree.Base?
    /// What's checked out in the folder now.
    let branch: String?
    /// The most letters of the branch's name there's room for.
    var most = 24

    var body: some View {
        Menu {
            Toggle(isOn: Binding(get: { copy == nil }, set: { _ in copy = nil })) {
                Text(branch.map { "Work on \($0)" } ?? "Work in the folder")
                Text("In the folder itself, with what's there now")
            }
            Divider()
            Toggle(isOn: Binding(get: { copy == .fresh }, set: { _ in copy = .fresh })) {
                Text("Own copy, from the main branch")
                Text("As it is online. Sessions can't overwrite each other")
            }
            Toggle(isOn: Binding(get: { copy == .head }, set: { _ in copy = .head })) {
                Text("Own copy, from \(branch ?? "what's here")")
                Text("With commits that aren't pushed yet")
            }
        } label: {
            let label = HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.branch").font(.system(size: 11))
                Text(copy != nil ? "Own copy" : Self.short(branch ?? "Branch", most))
            }
            if copy == nil { label } else { label.foregroundStyle(Theme.ink) }
        }
        .modifier(QuietMenu())
        .help(copy == nil ? "Claude works on \(branch ?? "this branch"), in the folder itself" : "Claude works in a separate copy of the project (a git worktree) on a new branch")
        .accessibilityLabel(copy == nil ? "Branch: \(branch ?? "unknown")" : "In its own copy of the project")
    }

    /// Menus don't shorten their own labels.
    static func short(_ name: String, _ most: Int = 24) -> String {
        name.count > most ? name.prefix(most / 2 + 1) + "…" + name.suffix(max(1, most / 2 - 2)) : name
    }
}
