import SwiftUI
import AppKit
import LanesCore

/// Lanes' look: calm, neutral and close to black (or white), so the conversation is what you see.
/// Colour is rare and always means something: clay for the one main action and for Claude at work,
/// green and red for lines added and removed, amber when something needs you. An account's own
/// colour shows only as a small mark beside its name. A purple version is in Settings > Look.
enum Theme {
    /// A colour with a light and a dark value, picked by SwiftUI's colour scheme (so it's
    /// also right in pictures drawn with ImageRenderer).
    struct Adaptive: ShapeStyle {
        let light: Color
        let dark: Color
        /// The same two in the purple palette.
        var purpleLight: Color?
        var purpleDark: Color?
        /// For surfaces: how much of the colour shows in the Glass look, over the blur.
        var glass: Double?
        /// The colour in the Matrix theme (which is dark otherwise).
        var matrix: Color?
        /// With Increase Contrast on in the Mac's settings, this one instead.
        var strong: (light: Color, dark: Color, matrix: Color)?

        func resolve(in environment: EnvironmentValues) -> Color {
            if environment.colorSchemeContrast == .increased, let strong {
                return environment.lanesMatrix ? strong.matrix : environment.colorScheme == .dark ? strong.dark : strong.light
            }
            if environment.lanesMatrix, let matrix { return matrix }
            let isDark = environment.colorScheme == .dark
            let color = environment.lanesPurple ? (isDark ? purpleDark ?? dark : purpleLight ?? light) : (isDark ? dark : light)
            if environment.lanesGlass, let glass { return color.opacity(glass) }
            return color
        }
    }

    private static func pair(_ light: UInt32, _ dark: UInt32, purple: (UInt32, UInt32)? = nil, opacity: Double = 1,
                             glass: Double? = nil, matrix: UInt32? = nil, matrixOpacity: Double = 1,
                             strong: (light: UInt32, dark: UInt32, matrix: UInt32, opacity: Double)? = nil) -> Adaptive {
        Adaptive(light: Color(hex: light).opacity(opacity), dark: Color(hex: dark).opacity(opacity),
                 purpleLight: purple.map { Color(hex: $0.0).opacity(opacity) }, purpleDark: purple.map { Color(hex: $0.1).opacity(opacity) },
                 glass: glass, matrix: matrix.map { Color(hex: $0).opacity(matrixOpacity) },
                 strong: strong.map { (Color(hex: $0.light).opacity($0.opacity), Color(hex: $0.dark).opacity($0.opacity), Color(hex: $0.matrix).opacity($0.opacity)) })
    }

    /// The Matrix theme's green.
    static let matrixGreen: UInt32 = 0x00FF41

    // MARK: Surfaces (see-through in the Glass look)

    /// The window, and the conversation on it. Clear in the Glass look: the blur is the page.
    static let canvas = pair(0xFFFFFF, 0x0C0C0B, purple: (0xFFFFFF, 0x17131F), glass: 0, matrix: 0x000000)
    /// The canvas's colour, never see-through: a switch's knob.
    static let canvasSolid = pair(0xFFFFFF, 0x0C0C0B, purple: (0xFFFFFF, 0x17131F), matrix: 0x000000)
    /// The sidebar.
    static let chrome = pair(0xF7F6F3, 0x141413, purple: (0xF6F3FB, 0x110E18), glass: 0.22, matrix: 0x020602)
    /// Panes beside the conversation, cards, menus: one step up from the canvas.
    static let surface = pair(0xF8F7F4, 0x161615, purple: (0xF8F5FE, 0x231D30), glass: 0.5, matrix: 0x071207)
    /// The writing box, the person's messages, file chips: a step up again.
    static let bubble = pair(0xF0EEE9, 0x21211F, purple: (0xEFEAFB, 0x2C243D), glass: 0.55, matrix: 0x0A1C0A)
    /// Wells: code, command output, gauge tracks.
    static let sunken = pair(0xF5F4F0, 0x111110, purple: (0xF3F0F9, 0x100D16), glass: 0.3, matrix: 0x000000)
    /// How much of the terminal's own background shows in the Glass look.
    static let glassTerminal: CGFloat = 0.28

    /// The app looks dark now: Lanes' Dark theme, or the Mac's for Match the Mac and Glass.
    @MainActor static var macIsDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
    /// A row under the pointer.
    static let hover = pair(0x1F1E1D, 0xFFFFFF, purple: (0x3B1F8F, 0xD9CCFF), opacity: 0.055, matrix: matrixGreen, matrixOpacity: 0.08)
    /// The row that's open.
    static let selected = pair(0x1F1E1D, 0xFFFFFF, purple: (0x3B1F8F, 0xD9CCFF), opacity: 0.09, matrix: matrixGreen, matrixOpacity: 0.14,
                               strong: (0x1F1E1D, 0xFFFFFF, matrixGreen, 0.2))
    /// Hairline borders.
    static let line = pair(0x1F1E1D, 0xFFFFFF, purple: (0x2A1A55, 0xD9CCFF), opacity: 0.09, matrix: matrixGreen, matrixOpacity: 0.22,
                           strong: (0x1F1E1D, 0xFFFFFF, matrixGreen, 0.5))

    // MARK: Text

    // Every one of them reads at 4.5 to 1 or better on every surface: people do read the quietest one.
    static let ink = pair(0x1F1E1D, 0xECEBE8, purple: (0x1B1426, 0xF3EFFA), matrix: matrixGreen)
    static let inkSecondary = pair(0x5A5852, 0xA5A39C, purple: (0x544A64, 0xB9AFCB), matrix: 0x00C433, strong: (0x33312E, 0xD5D3CD, 0x00E63A, 1))
    static let inkTertiary = pair(0x6E6C65, 0x8A8780, purple: (0x6F6582, 0x9A8FB0), matrix: 0x0B9B30, strong: (0x45433F, 0xBDBAB3, 0x00C433, 1))

    // MARK: Accent

    /// Clay: the send button, Claude at work, links under the pointer. Use it once on a screen.
    static let accent = pair(0xC96442, 0xD97757, purple: (0x6B46E5, 0xA98CFF), matrix: matrixGreen)
    /// Behind white text: buttons. A little deeper, so the words on it are easy to read.
    static let accentFill = pair(0xBC5938, 0xBC5938, purple: (0x6B46E5, 0x7350E6), matrix: matrixGreen)
    /// The accent as a plain colour, for `.tint`, which follows the Mac's light or dark.
    static func tint(purple: Bool) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: purple ? (dark ? 0x8E6CFF : 0x6B46E5) : (dark ? 0xD97757 : 0xC96442))
        })
    }
    static let good = pair(0x277548, 0x5FC58A, purple: (0x1F8A57, 0x6FD6A0), matrix: matrixGreen)
    static let caution = pair(0x935E00, 0xE5B25D, purple: (0x935E00, 0xFFC95C), matrix: 0xD8FF3A)
    static let danger = pair(0xC0392B, 0xE8695F, purple: (0xC42F45, 0xFF7A8A), matrix: 0xFF5A4D)
    /// Gauges, and something on another computer.
    static let remote = pair(0x2F6FCB, 0x5A9BF0, purple: (0x2A66C4, 0x7DB4FF))

    // MARK: Type and shape

    /// Headings: the Mac's own sans, tight and quiet. Only the greeting on an empty page is serif.
    static func title(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font { .system(size: size, weight: weight) }
    static func greeting(_ size: CGFloat) -> Font { .system(size: size, weight: .regular, design: .serif) }
    static let pageTitle = title(22)
    static let sectionTitle = title(14)
    /// Conversation text.
    /// Reading text at its usual size (`chatTextSize`: as the person set it).
    static let bodySize: CGFloat = 14

    /// Cards and panes.
    static let radius: CGFloat = 12
    /// Buttons, rows, chips.
    static let smallRadius: CGFloat = 8
    /// The bar along the top of the sidebar and of each pane, level with the window's buttons.
    static let barHeight: CGFloat = 40
}

/// A page's words: one column, as wide and as far down on every page.
struct PageColumn: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, 32).padding(.top, 36).padding(.bottom, 40)
            .frame(maxWidth: .infinity)
    }
}

/// The page's one main action: clay with white text.
struct PrimaryButtonStyle: ButtonStyle {
    /// For a page with one thing to do.
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, large: large)
    }

    private struct Styled: View {
        let configuration: Configuration
        let large: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.lanesMatrix) private var matrix

        var body: some View {
            configuration.label
                .font(.system(size: large ? 14 : 13, weight: .medium))
                .foregroundStyle(matrix ? Color.black : Color.white)
                .padding(.horizontal, large ? 20 : 12)
                .padding(.vertical, large ? 10 : 6)
                .background(Theme.accentFill.opacity(configuration.isPressed ? 0.82 : 1),
                            in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Rectangle())
        }
    }
}

/// Everything else: a card-coloured button with a hairline, quiet until pressed.
struct QuietButtonStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, compact: compact)
    }

    private struct Styled: View {
        let configuration: Configuration
        let compact: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: compact ? 12 : 13, weight: .medium))
                .foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.ink))
                .padding(.horizontal, compact ? 9 : 12)
                .padding(.vertical, compact ? 4 : 6)
                .background(configuration.isPressed || hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(Theme.surface),
                            in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
                    .strokeBorder(Theme.line, lineWidth: 1))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Either button style, chosen at run time.
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView

    init<S: ButtonStyle>(_ style: S) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }

    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

extension EnvironmentValues {
    /// The Glass look is on: surfaces are see-through over a blur of what's behind the window.
    @Entry var lanesGlass = false
    /// The Matrix theme is on: green on black.
    @Entry var lanesMatrix = false
    /// The purple palette is on.
    @Entry var lanesPurple = false
}

/// What's behind the window, blurred: the Glass look's page.
struct GlassBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// Lanes' theme for a window: in Glass, the blur behind everything and see-through surfaces;
/// in Matrix, green on black. Light and dark are set for the whole app (`AppModel.applyAppearance`).
struct LanesLook: ViewModifier {
    @Environment(AppModel.self) private var model
    /// The main and conversation windows; Settings and the menu bar keep the system's background.
    var window = true

    func body(content: Content) -> some View {
        let glass = window && model.preferences.appearance == .glass
        let matrix = model.preferences.appearance == .matrix
        let purple = model.preferences.palette == .purple
        content
            .environment(\.lanesPurple, purple)
            .environment(\.lanesGlass, glass)
            .environment(\.lanesMatrix, matrix)
            .tint(matrix ? Color(hex: Theme.matrixGreen) : Theme.tint(purple: purple))
            .background {
                if glass { GlassBackground().ignoresSafeArea() }
            }
    }
}
