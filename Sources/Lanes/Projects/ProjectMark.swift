import SwiftUI
import LanesCore

/// A project's icon on a soft square of its colour.
struct ProjectIcon: View {
    let symbol: String
    let color: AccountColor
    var size: CGFloat = 26

    init(_ project: LanesProject, size: CGFloat = 26) { self.init(symbol: project.symbol, color: project.color, size: size) }
    init(symbol: String, color: AccountColor, size: CGFloat = 26) { (self.symbol, self.color, self.size) = (symbol, color, size) }

    var body: some View {
        ProjectGlyph(symbol: symbol, color: color, size: (size * 0.48).rounded())
            .frame(width: size, height: size)
            .background(ProjectInk(color).opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The icon alone, where there's little room.
struct ProjectGlyph: View {
    let symbol: String
    let color: AccountColor
    var size: CGFloat = 12

    init(_ project: LanesProject, size: CGFloat = 12) { self.init(symbol: project.symbol, color: project.color, size: size) }
    init(symbol: String, color: AccountColor, size: CGFloat = 12) { (self.symbol, self.color, self.size) = (symbol, color, size) }

    var body: some View {
        Image(systemName: symbol).font(.system(size: size, weight: .medium)).foregroundStyle(ProjectInk(color)).accessibilityHidden(true)
    }
}

/// A project's colour as ink: deeper on white, where the plain one would be hard to see, and green in Matrix.
struct ProjectInk: ShapeStyle {
    let color: AccountColor
    init(_ color: AccountColor) { self.color = color }

    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        if environment.lanesMatrix { return Color(hex: Theme.matrixGreen) }
        return environment.colorScheme == .dark ? color.color : color.color.mix(black: color == .yellow ? 0.42 : 0.2)
    }
}

extension Color {
    func mix(black share: Double) -> Color {
        guard let rgb = NSColor(self).usingColorSpace(.sRGB) else { return self }
        return Color(.sRGB, red: rgb.redComponent * (1 - share), green: rgb.greenComponent * (1 - share), blue: rgb.blueComponent * (1 - share), opacity: 1)
    }
}

/// The icon as a button: a click chooses another, and its colour.
struct ProjectIconButton: View {
    @Binding var symbol: String
    @Binding var color: AccountColor
    var size: CGFloat = 40
    /// Chosen by hand, so it stops following the name.
    var picked: () -> Void = {}
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        Button { open.toggle() } label: {
            ProjectIcon(symbol: symbol, color: color, size: size)
                .overlay(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).strokeBorder(Theme.inkTertiary, lineWidth: hovering || open ? 1 : 0))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .help("Its icon and colour").accessibilityLabel("Icon and colour")
        .popover(isPresented: $open, arrowEdge: .bottom) { choices }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                ForEach(AccountColor.allCases, id: \.self) { one in
                    Button { color = one } label: {
                        Circle().fill(one.color).frame(width: 16, height: 16)
                            .overlay(Circle().strokeBorder(Theme.ink, lineWidth: color == one ? 1.5 : 0).padding(-3)).contentShape(Circle().inset(by: -4))
                    }
                    .buttonStyle(.plain).help(one.displayName).accessibilityLabel(one.displayName).accessibilityAddTraits(color == one ? .isSelected : [])
                }
            }
            .padding(.horizontal, 5)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 3), count: 8), spacing: 3) {
                ForEach(ProjectSymbol.all.contains(symbol) ? ProjectSymbol.all : [symbol] + ProjectSymbol.all.dropLast(), id: \.self) { one in
                    SymbolChoice(symbol: one, color: color, on: one == symbol) { symbol = one; picked(); open = false }
                }
            }
        }
        .padding(14).background(Rectangle().fill(Theme.surface).padding(-40))
    }

    private struct SymbolChoice: View {
        let symbol: String
        let color: AccountColor
        let on: Bool
        let choose: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: choose) {
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(on ? AnyShapeStyle(ProjectInk(color)) : hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                    .frame(width: 28, height: 28)
                    .background(on ? AnyShapeStyle(ProjectInk(color).opacity(0.16)) : hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityLabel(symbol.replacingOccurrences(of: ".", with: " ")).accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

/// Who does something in a project, and with which model: a button that lists every agent's models.
struct AgentButton: View {
    @Environment(AppModel.self) private var model
    @Binding var agent: LanesProject.Agent
    /// Says who Claude would be here when no account was chosen.
    let project: LanesProject
    /// Under the writing box: as plain as the buttons there.
    var quiet = false
    @State private var open = false

    var body: some View {
        let sections = model.makerSections(for: nil), found = chosen(sections)
        let button = Button { open.toggle() } label: {
            HStack(spacing: 6) {
                MakerMark(maker: agent.maker, size: 13)
                Text(Self.name(agent, model, project)).lineLimit(1).truncationMode(.middle)
                if !quiet { Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.inkTertiary) }
            }
        }
        .accessibilityLabel("Agent: \(Self.name(agent, model, project))").help("The agent and its model. Choose another.")
        .popover(isPresented: $open, arrowEdge: quiet ? .top : .bottom) {
            ModelList(sections: sections, isChosen: { $0.maker == agent.maker && $1.id == agent.model && ($0.account == nil || agent.account == nil || $0.account?.id == agent.account) },
                      choose: { section, one in
                agent = .init(maker: section.maker, account: section.account?.id, model: one.id, effort: one.efforts.contains { $0.id == agent.effort } ? agent.effort : nil)
                open = false
            }, close: { open = false }).environment(model)
        }
        HStack(spacing: quiet ? 0 : 6) {
            if quiet { button.buttonStyle(ComposerButtonStyle()).fixedSize() } else { button.buttonStyle(QuietButtonStyle()).fixedSize() }
            if let one = found, !one.efforts.isEmpty {
                let menu = Menu {
                    Toggle("Usual", isOn: Binding(get: { agent.effort == nil }, set: { _ in agent.effort = nil }))
                    Divider()
                    ForEach(one.efforts) { effort in Toggle(effort.name, isOn: Binding(get: { agent.effort == effort.id }, set: { _ in agent.effort = effort.id })) }
                } label: { Text(one.efforts.first { $0.id == agent.effort }?.name ?? "Usual effort").lineLimit(1) }
                    .menuStyle(.button).menuIndicator(.hidden).fixedSize().help("How hard it thinks").accessibilityLabel("Effort")
                if quiet { menu.buttonStyle(ComposerButtonStyle()) } else { menu.buttonStyle(QuietButtonStyle()) }
            }
        }
    }

    private func chosen(_ sections: [MakerSection]) -> MakerModel? {
        sections.first { $0.maker == agent.maker }?.models.first { $0.id == agent.model }
    }

    /// "Codex · GPT-5.6", "Claude · Work": the account when there are several, the model when one was chosen.
    static func name(_ agent: LanesProject.Agent, _ model: AppModel, _ project: LanesProject) -> String {
        let models = agent.maker == .claude ? AppModel.claudeModels : model.crew.status(agent.maker).check.models
        let whose = agent.maker == .claude && model.accounts.count > 1 ? model.account(for: agent, in: project).map { model.displayName($0) } : nil
        return [agent.maker.name, agent.model.map { id in models.first { $0.id == id }?.name ?? id }, whose].compactMap { $0 }.joined(separator: " · ")
    }
}
