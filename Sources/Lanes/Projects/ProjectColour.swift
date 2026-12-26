import SwiftUI
import LanesCore

extension EnvironmentValues {
    /// In a project's own conversation: the project's colour.
    @Entry var projectColor: AccountColor?
}

/// Behind what the person says: in a project's own conversation, with a breath of its colour.
struct BubbleFill: ViewModifier {
    @Environment(\.projectColor) private var color
    @Environment(\.lanesMatrix) private var matrix
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content.background {
            ZStack {
                shape.fill(Theme.bubble)
                if let color, !matrix { shape.fill(ProjectInk(color).opacity(scheme == .dark ? 0.1 : 0.08)) }
            }
        }
    }
}

/// Round the send button there, once there's something to send: a thin ring of it.
struct ProjectRing: ViewModifier {
    let shown: Bool
    @Environment(\.projectColor) private var color
    @Environment(\.lanesMatrix) private var matrix

    func body(content: Content) -> some View {
        content.overlay {
            if shown, let color, !matrix { RoundedRectangle(cornerRadius: Theme.smallRadius + 2.5, style: .continuous).strokeBorder(ProjectInk(color).opacity(0.75), lineWidth: 1.25).padding(-3).allowsHitTesting(false) }
        }
    }
}

/// A project's colour behind small words in the canvas's own colour ("New", a count): deep enough to read them on.
struct ProjectFill: ShapeStyle {
    let color: AccountColor
    init(_ color: AccountColor) { self.color = color }

    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        if environment.lanesMatrix { return Color(hex: Theme.matrixGreen) }
        if environment.colorScheme == .dark { return color == .graphite ? Color(hex: 0x8A99AE) : color.color }
        return color.color.mix(black: color == .yellow ? 0.52 : 0.32)
    }
}
