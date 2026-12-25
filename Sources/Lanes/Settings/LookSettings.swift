import SwiftUI
import LanesCore

/// Settings: light or dark, the colours, and the size of the words.
struct LookSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.narrowRows) private var narrow

    var body: some View {
        PageSection(title: Setting.theme.title) {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: narrow ? 3 : 5), alignment: .leading, spacing: 12) {
                    ForEach(Preferences.Appearance.allCases, id: \.self) { look in
                        LookCard(look: look, purple: model.preferences.palette == .purple, chosen: model.preferences.appearance == look) {
                            model.updatePreferences { $0.appearance = look }
                        }
                    }
                }
                Text(themeNote).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(3)
                if model.preferences.appearance != .matrix {
                    RowGroup {
                        SettingRow(.colours) { QuietSwitch(choices: [(.calm, "Calm"), (.purple, "Purple")], selection: model.binding(\.palette)) }
                    }
                }
            }
        }
        PageSection(title: "Words") {
            RowGroup {
                SettingRow(.chatSize) { SizeStepper(name: "text", size: model.binding(\.chatFontSize), range: Preferences.chatFontSizes, usual: Preferences().chatFontSize) }
                RowLine()
                ChatSample(size: model.preferences.chatFontSize)
            }
        }
    }

    private var themeNote: String {
        switch model.preferences.appearance {
        case .glass: "See-through, over a blur of what's behind the window, terminals included. Light or dark as the Mac is set."
        case .matrix: "Green on black, terminals included."
        case .system: "Light or dark as the Mac is set, terminals included."
        default: "For the whole app, terminals included."
        }
    }
}

/// Smaller, the size now, bigger; and the way back to the usual size.
struct SizeStepper: View {
    let name: String
    @Binding var size: Double
    let range: ClosedRange<Double>
    let usual: Double

    var body: some View {
        HStack(spacing: 2) {
            if size != usual { Button("Usual size") { size = usual } }
            Button { size = max(range.lowerBound, size - 1) } label: { Image(systemName: "minus") }.disabled(size <= range.lowerBound)
                .help("Smaller").accessibilityLabel("Smaller \(name)")
            Text("\(Int(size))").font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.ink).frame(width: 24).accessibilityLabel("Size \(Int(size))")
            Button { size = min(range.upperBound, size + 1) } label: { Image(systemName: "plus") }.disabled(size >= range.upperBound)
                .help("Bigger").accessibilityLabel("Bigger \(name)")
        }
        .buttonStyle(PaneButtonStyle())
    }
}

/// A message and its answer, as big as a chat would show them.
private struct ChatSample: View {
    let size: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Why is the total a cent off?").padding(.horizontal, 12).padding(.vertical, 8)
                .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
            Text("Each line was rounded before they were added up. Now the sum is rounded once, at the end.")
        }
        .font(.system(size: size)).lineSpacing(4.5).foregroundStyle(Theme.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .accessibilityElement(children: .ignore).accessibilityLabel("A sample of a chat at this size")
    }
}

/// One of the looks, as a small window wearing it.
private struct LookCard: View {
    let look: Preferences.Appearance
    let purple: Bool
    let chosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 7) {
                // Each wears its own look, whichever the window has on.
                picture.environment(\.lanesGlass, false).environment(\.lanesMatrix, false)
                    .frame(height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                    .padding(3)
                    .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius + 3, style: .continuous).strokeBorder(Theme.ink, lineWidth: chosen ? 1.5 : 0))
                Text(name).font(.system(size: 12, weight: chosen ? .medium : .regular)).foregroundStyle(chosen ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).frame(maxWidth: .infinity)
        .accessibilityLabel(name).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var name: String {
        switch look {
        case .system: "Match the Mac"
        case .light: "Light"
        case .dark: "Dark"
        case .glass: "Glass"
        case .matrix: "Matrix"
        }
    }

    @ViewBuilder private var picture: some View {
        switch look {
        case .light: window.environment(\.colorScheme, .light)
        case .dark: window.environment(\.colorScheme, .dark)
        case .matrix: window.environment(\.colorScheme, .dark).environment(\.lanesMatrix, true)
        case .system:
            window.environment(\.colorScheme, .light)
                .overlay { window.environment(\.colorScheme, .dark).mask(alignment: .trailing) { GeometryReader { geo in Rectangle().frame(width: geo.size.width / 2).offset(x: geo.size.width / 2) } } }
        case .glass:
            window.environment(\.colorScheme, .dark).environment(\.lanesGlass, true)
                .background(LinearGradient(colors: [Color(hex: 0x5C7C8A), Color(hex: 0x8C7A9C), Color(hex: 0xB08874)], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    private var window: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(0..<4) { Capsule().fill(Theme.inkTertiary.opacity($0 == 1 ? 1 : 0.5)).frame(width: 14, height: 2.5) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).padding(.top, 9).background(Theme.chrome)
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(Theme.bubble).frame(width: 24, height: 7).frame(maxWidth: .infinity, alignment: .trailing)
                Capsule().fill(Theme.inkSecondary).frame(height: 2.5)
                Capsule().fill(Theme.inkSecondary).frame(width: 34, height: 2.5)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 3).fill(Theme.bubble).frame(height: 10)
                    .overlay(alignment: .trailing) { RoundedRectangle(cornerRadius: 1.5).fill(Theme.accentFill).frame(width: 6, height: 6).padding(.trailing, 2) }
            }
            .padding(6).background(Theme.canvas)
        }
        .environment(\.lanesPurple, purple && look != .matrix)
    }
}
