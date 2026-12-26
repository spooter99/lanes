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
        .help(copy == nil ? "Works on \(branch ?? "this branch"), in the folder itself" : "Works in a separate copy of the project (a git worktree) on a new branch")
        .accessibilityLabel(copy == nil ? "Branch: \(branch ?? "unknown")" : "In its own copy of the project")
    }

    /// Menus don't shorten their own labels.
    static func short(_ name: String, _ most: Int = 24) -> String {
        name.count > most ? name.prefix(most / 2 + 1) + "…" + name.suffix(max(1, most / 2 - 2)) : name
    }
}
