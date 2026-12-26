import SwiftUI
import AppKit
import LanesCore

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

extension AccountColor {
    var color: Color { Color(hex: hex) }
}

/// The account's colour dot.
struct AccountDot: View {
    let color: AccountColor
    var size: CGFloat = 10

    var body: some View {
        Circle()
            .fill(color.color)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
    }
}

/// A big round badge with the account's initial.
struct AccountBadge: View {
    let account: Account
    /// The name shown (the signed-in email by default); its first letter goes in the badge.
    var title: String?
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            Circle().fill(account.color.color)
            Text(String((title ?? account.name).prefix(1)).uppercased())
                .font(Theme.title(size * 0.46))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

extension ConversationActivity {
    /// In a word or two, for lists: "Working", "Needs permission", "Ready"…
    var label: String {
        switch self {
        case .working: return "Working"
        case .needsYou(let what): return what
        case .unseen: return "Finished"
        case .idle: return "Ready"
        case .stopped: return "Not running"
        }
    }

    /// Waiting for the person: a permission, a question, a sign-in.
    var needsYou: Bool {
        if case .needsYou = self { return true }
        return false
    }
}

/// How a conversation is doing, in the sidebar and pane headers. Each state has its own shape, so
/// it never rests on colour alone: a turning arc while it works, a hand or a question mark when it
/// needs you, a tick when it finished unseen, nothing when idle. A terminal shows its mark.
struct ActivityIndicator: View {
    let activity: ConversationActivity
    var isShell = false
    var size: CGFloat = 12
    /// Whose work it is: Claude's shows its spark, another's an arc in its own colour.
    var maker = Maker.claude

    var body: some View {
        mark
            .accessibilityElement()
            .accessibilityLabel(isShell && [.idle, .stopped].contains(activity) ? "Terminal" : activity.label)
            .accessibilityHidden(!isShell && [.idle, .stopped].contains(activity))
    }

    @ViewBuilder private var mark: some View {
        switch activity {
        case .working:
            Spinner(size: size - 1, maker: maker)
        case .needsYou(let what):
            Image(systemName: what == "Has a question" ? "questionmark.circle.fill" : "hand.raised.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Theme.caution)
                .help(what)
        case .unseen:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Theme.good)
                .help("Finished, not opened yet")
        case .idle, .stopped:
            if isShell {
                Image(systemName: "terminal").font(.system(size: size - 2))
                    .foregroundStyle(activity == .stopped ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.good))
            } else {
                Color.clear.frame(width: 7, height: 7)
            }
        }
    }
}

/// Something is going on. Claude's own work shows its spark; anything else, a quiet arc that turns.
struct Spinner: View {
    var size: CGFloat = 11
    /// In grey: something else goes on, beside an agent's own work.
    var quiet = false
    var maker = Maker.claude
    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let colour = quiet ? Theme.inkSecondary : maker.tint
        if !quiet, maker == .claude {
            ClaudeSpark(size: size + 3)
        } else if reduceMotion {
            Image(systemName: "ellipsis.circle").font(.system(size: size, weight: .semibold)).foregroundStyle(colour).help("Working")
        } else {
            TurningArc(color: NSColor(colour.resolve(in: environment))).frame(width: size, height: size).help("Working")
        }
    }
}

/// The arc, turned by Core Animation: macOS moves it, so Lanes itself does no work for it. (A
/// SwiftUI animation that repeats for ever lays the whole window out again for every frame.)
struct TurningArc: NSViewRepresentable {
    let color: NSColor
    /// Its width; nil: what suits its size.
    var line: CGFloat?

    func makeNSView(context: Context) -> ArcView { ArcView() }
    func updateNSView(_ view: ArcView, context: Context) { (view.color, view.line) = (color, line) }

    final class ArcView: NSView {
        private let arc = CAShapeLayer()
        var color: NSColor = .controlAccentColor { didSet { arc.strokeColor = color.cgColor } }
        var line: CGFloat?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            arc.fillColor = nil
            arc.lineCap = .round
            arc.strokeStart = 0.1
            arc.strokeEnd = 0.78
            layer?.addSublayer(arc)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            arc.frame = bounds
            arc.lineWidth = line ?? max(1.6, bounds.width / 6.5)
            arc.path = CGPath(ellipseIn: bounds.insetBy(dx: arc.lineWidth / 2, dy: arc.lineWidth / 2), transform: nil)
            CATransaction.commit()
        }

        /// Layers lose their animations when they leave a window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, arc.animation(forKey: "turn") == nil else { return }
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * Double.pi
            turn.duration = 0.95
            turn.repeatCount = .infinity
            arc.add(turn, forKey: "turn")
        }
    }
}

/// Road markings that run past while Claude works, in the account's colour.
struct RoadMarks: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Marks(color: NSColor(color), moving: !reduceMotion)
            .frame(width: 46, height: 5)
            .accessibilityHidden(true)
    }

    private struct Marks: NSViewRepresentable {
        let color: NSColor
        let moving: Bool

        func makeNSView(context: Context) -> MarksView { MarksView(moving: moving) }
        func updateNSView(_ view: MarksView, context: Context) { view.color = color }
    }

    final class MarksView: NSView {
        private let line = CAShapeLayer()
        private let fade = CAGradientLayer()
        private let moving: Bool
        var color: NSColor = .controlAccentColor { didSet { line.strokeColor = color.cgColor } }

        init(moving: Bool) {
            self.moving = moving
            super.init(frame: .zero)
            wantsLayer = true
            line.lineDashPattern = [11, 8]
            line.lineCap = .butt
            fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
            fade.locations = [0, 0.25, 0.75, 1]
            fade.startPoint = CGPoint(x: 0, y: 0.5)
            fade.endPoint = CGPoint(x: 1, y: 0.5)
            layer?.addSublayer(line)
            layer?.mask = fade
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            line.frame = bounds
            fade.frame = bounds
            line.lineWidth = bounds.height * 0.7
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: bounds.midY))
            path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.midY))
            line.path = path
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard moving, window != nil, line.animation(forKey: "drive") == nil else { return }
            let drive = CABasicAnimation(keyPath: "lineDashPhase")
            drive.fromValue = 19
            drive.toValue = 0
            drive.duration = 0.55
            drive.repeatCount = .infinity
            line.add(drive, forKey: "drive")
        }
    }
}

/// A rounded label, e.g. "Signed in" or "Ultra".
struct Pill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

/// A one-line summary of an account's sign-in.
@MainActor
func signInSummary(_ status: AccountStatus) -> (text: String, ok: Bool) {
    if let auth = status.auth {
        if auth.isClaudeAISignIn {
            var text = "Signed in"
            if let plan = auth.planName { text += " · \(plan)" }
            return (text, true)
        }
        if auth.loggedIn { return ("Signed in with \(auth.authMethod)", false) }
        return ("Not signed in", false)
    }
    if status.authError != nil { return ("Status unknown", false) }
    return ("Checking…", true)
}

// MARK: Pages

/// A page's part: a small heading, perhaps a line about it and an action, then what it holds,
/// straight on the page.
struct PageSection<Trailing: View, Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(Theme.sectionTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary) }
                }
                Spacer(minLength: 8)
                trailing
            }
            .modifier(Findable(title: title, heading: true))
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PageSection where Trailing == EmptyView {
    init(title: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, detail: detail, trailing: { EmptyView() }, content: content)
    }
}

/// Settings that belong together, on one soft card. Put a `RowLine` between rows.
struct RowGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

/// The hairline between two rows of a `RowGroup`.
struct RowLine: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14) }
}

extension EnvironmentValues {
    /// Where Settings' search led (`Findable.id`): it's lit for a moment.
    @Entry var litSetting: String?
    /// There's little room: a wide control goes under its words instead of squeezing them.
    @Entry var narrowRows = false
}

/// A row, or a section's heading, that Settings' search can go to by its title.
struct Findable: ViewModifier {
    let title: String
    var heading = false
    @Environment(\.litSetting) private var lit

    static func id(_ title: String, heading: Bool = false) -> String { (heading ? "section " : "setting ") + title }

    func body(content: Content) -> some View {
        let id = Self.id(title, heading: heading)
        content
            .background {
                RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).fill(Theme.caution.opacity(lit == id ? 0.16 : 0)).padding(heading ? -6 : 4)
                    .animation(.easeOut(duration: 0.3), value: lit == id)
            }
            .id(id)
    }
}

/// One setting: what it is, perhaps a line about it, and its control on the right.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: Control
    @Environment(\.narrowRows) private var narrow

    var body: some View {
        let layout = narrow ? AnyLayout(NarrowRow()) : AnyLayout(HStackLayout(spacing: 16))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundStyle(Theme.ink)
                if let detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(minHeight: 42)
        .modifier(Findable(title: title))
    }
}

/// A row where there's little room: words, a spacer, then the control, which goes under the words
/// when it would leave them too narrow to read.
private struct NarrowRow: Layout {
    private let gap: CGFloat = 16, below: CGFloat = 8, leastWords: CGFloat = 170

    private struct Sizes { var words = CGSize.zero, controls: [CGSize] = [], width: CGFloat = 0, height: CGFloat = 0, under = false }

    private func measure(_ width: CGFloat, _ subviews: Subviews) -> Sizes {
        var sizes = Sizes()
        sizes.controls = subviews.dropFirst(2).map { $0.sizeThatFits(.unspecified) }.map { CGSize(width: min($0.width, width), height: $0.height) }
        sizes.width = sizes.controls.reduce(0) { $0 + $1.width } + gap * CGFloat(max(0, sizes.controls.count - 1))
        sizes.height = sizes.controls.map(\.height).max() ?? 0
        let beside = sizes.width > 0 ? width - sizes.width - gap : width
        sizes.under = beside < min(leastWords, subviews[0].sizeThatFits(.unspecified).width)
        sizes.words = subviews[0].sizeThatFits(ProposedViewSize(width: sizes.under ? width : beside, height: nil))
        return sizes
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.map { $0.isFinite ? $0 : 400 } ?? 400
        let sizes = measure(width, subviews)
        return CGSize(width: width, height: sizes.under ? sizes.words.height + below + sizes.height : max(sizes.words.height, sizes.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = measure(bounds.width, subviews)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: sizes.under ? bounds.minY : bounds.midY), anchor: sizes.under ? .topLeading : .leading, proposal: ProposedViewSize(sizes.words))
        var x = sizes.under ? bounds.minX : bounds.maxX - sizes.width
        for (control, size) in zip(subviews.dropFirst(2), sizes.controls) {
            control.place(at: CGPoint(x: x, y: sizes.under ? bounds.maxY - sizes.height / 2 : bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
            x += size.width + gap
        }
    }
}

/// A setting that's on or off. Its words are part of the switch.
struct SwitchRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundStyle(Theme.ink)
                if let detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .toggleStyle(QuietToggleStyle())
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(minHeight: 42)
        .modifier(Findable(title: title))
    }
}

/// A switch in the page's own ink: on is dark on light, or light on dark.
struct QuietToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            Button { configuration.isOn.toggle() } label: {
                HStack(spacing: 16) {
                    configuration.label.opacity(isEnabled ? 1 : 0.7)
                    Spacer(minLength: 0)
                    Capsule().fill(configuration.isOn ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkTertiary.opacity(0.45)))
                        .frame(width: 30, height: 18)
                        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                            Circle().fill(Theme.canvasSolid).frame(width: 14, height: 14).padding(2)
                        }
                        .animation(.easeOut(duration: 0.15), value: configuration.isOn)
                        .opacity(isEnabled ? 1 : 0.4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(BareButtonStyle())
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        }
    }
}

/// Only its label: nothing changes when it's pressed or can't be.
private struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// A few choices in a row, the chosen one lightly filled. For Preview or Code, and the like.
struct QuietSwitch<Value: Hashable>: View {
    let choices: [(value: Value, name: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.value) { choice in
                Choice(name: choice.name, on: choice.value == selection) { selection = choice.value }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private struct Choice: View {
        let name: String
        let on: Bool
        let choose: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: choose) {
                Text(name).font(.system(size: 12, weight: on ? .medium : .regular))
                    .foregroundStyle(on || hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                    .lineLimit(1).fixedSize().padding(.horizontal, 8).frame(height: 22)
                    .background(on ? AnyShapeStyle(Theme.selected) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

/// A choice from a list, as a quiet button that says what's chosen.
struct QuietPicker<Value: Hashable, Choices: View>: View {
    let name: String
    let chosen: String
    @Binding var selection: Value
    @ViewBuilder var choices: Choices

    var body: some View {
        Menu {
            Picker(name, selection: $selection) { choices }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(chosen).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.inkTertiary)
            }
        }
        .menuStyle(.button).buttonStyle(QuietButtonStyle()).menuIndicator(.hidden)
        .accessibilityLabel("\(name): \(chosen)")
    }
}

/// An icon, or a word, in a pane's header: plain until the pointer is over it.
struct PaneButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            let lit = isEnabled && (hovering || configuration.isPressed)
            configuration.label.font(.system(size: 12, weight: .medium)).lineLimit(1)
                .foregroundStyle(lit ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                .padding(.horizontal, 6).frame(minWidth: 26, minHeight: 24)
                .background(lit ? AnyShapeStyle(configuration.isPressed ? Theme.selected : Theme.hover) : AnyShapeStyle(.clear),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

extension View {
    /// A text field in Lanes' own shape: a soft fill, and a clearer edge while the cursor is in it.
    /// `grows`: with the lines written in it.
    func quietField(grows: Bool = false) -> some View { modifier(QuietField(grows: grows)) }

    /// What to write in an empty field, in Lanes' own ink: macOS draws a field's own prompt too pale to read.
    func prompt(_ words: String, shown: Bool) -> some View {
        accessibilityLabel(words).background(alignment: .leading) {
            if shown { Text(words).lineLimit(1).foregroundStyle(Theme.inkTertiary).allowsHitTesting(false).accessibilityHidden(true) }
        }
    }
}

/// What scrolls sideways goes on past its start or its end.
struct ScrollEnds: Equatable {
    var before = false, after = false

    init() {}

    /// `content`: where all of it is, in the space of what's in view, which is `width` wide.
    init(_ content: CGRect, in width: CGFloat) { (before, after) = (content.minX < -4, content.maxX > width + 4) }
}

extension View {
    /// Fades out at the ends where it goes on out of sight.
    func fading(_ more: ScrollEnds, before: CGFloat = 34, after: CGFloat = 46) -> some View {
        mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(more.before ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing).frame(width: before)
                Rectangle()
                LinearGradient(colors: [.black, .black.opacity(more.after ? 0 : 1)], startPoint: .leading, endPoint: .trailing).frame(width: after)
            }
        }
    }
}

/// Scrolls sideways when it doesn't fit, and fades at the ends where it goes on.
struct FadingRow<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var width: CGFloat = 0
    @State private var more = ScrollEnds()

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content.onGeometryChange(for: ScrollEnds.self) { [width] in ScrollEnds($0.frame(in: .named("row")), in: width) } action: { more = $0 }
        }
        .coordinateSpace(.named("row")).fading(more, before: 24, after: 24)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// Scrolls up and down, and fades at the foot while there's more: what's cut off never looks like the end.
struct FadingScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 0
    @State private var goesOn = false

    var body: some View {
        ScrollView {
            content.onGeometryChange(for: Bool.self) { [height] in $0.frame(in: .named("fading")).maxY > height + 4 } action: { goesOn = $0 }
        }
        .coordinateSpace(.named("fading"))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .black.opacity(goesOn ? 0.08 : 1)], startPoint: .top, endPoint: .bottom).frame(height: min(30, height * 0.35))
            }
        }
    }
}

private struct QuietField: ViewModifier {
    let grows: Bool
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.ink).focused($focused)
            .padding(.horizontal, 10).padding(.vertical, grows ? 7 : 0).frame(minHeight: 30, maxHeight: grows ? nil : 30)
            .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
                .strokeBorder(Theme.inkTertiary, lineWidth: focused ? 1 : 0))
    }
}

/// A message strip with an icon. Only trouble has a colour.
struct Notice: View {
    enum Kind { case info, success, warning, error }
    let kind: Kind
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: kind == .info ? "info.circle" : kind == .success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(tint)
            // A line limit, never `fixedSize`: notices sit at the top of the window and above
            // terminals, where SwiftUI measures the window's minimum size at a tiny width, and a
            // fixed-height notice grows tall enough to push the whole window off its top edge.
            Text(text).foregroundStyle(Theme.ink).lineSpacing(2).lineLimit(6)
        }
        .help(text)
        .font(.system(size: 12.5))
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var tint: AnyShapeStyle {
        switch kind {
        case .info: return AnyShapeStyle(Theme.inkSecondary)
        case .success: return AnyShapeStyle(Theme.good)
        case .warning: return AnyShapeStyle(Theme.caution)
        case .error: return AnyShapeStyle(Theme.danger)
        }
    }
}

/// Copies text and briefly says so.
struct CopyButton: View {
    let text: String
    var label = "Copy"
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : label) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        }
    }
}

/// A command to run in a terminal, with a copy button.
struct CommandBox: View {
    let command: String

    var body: some View {
        HStack(spacing: 8) {
            Text(command)
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink)
                .lineLimit(2).textSelection(.enabled)
            Spacer(minLength: 0)
            CopyButton(text: command).buttonStyle(PaneButtonStyle())
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
    }
}

/// What's left of the 5-hour or weekly window: a thin gauge, and when it starts again.
struct UsageBar: View {
    let title: String
    let window: UsageReport.Window

    var body: some View {
        let left = max(0, min(100, 100 - window.usedPercent))
        let fill: AnyShapeStyle = left <= 10 ? AnyShapeStyle(Theme.danger) : left <= 30 ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.remote)
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                Spacer(minLength: 8)
                Text(left < 0.5 ? "Used up" : "\(Int(left.rounded()))% left").font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.selected)
                    Capsule().fill(fill).frame(width: max(left < 0.5 ? 0 : 4, geo.size.width * left / 100))
                }
            }
            .frame(height: 4)
            Text(window.resetsAt.map { "Starts again \(UsageLeftPill.when($0))" } ?? " ").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// How much of one usage window is left, as a small pill that fills like a gauge:
/// the account's colour, orange at 30% or less, red at 10% or less.
struct UsageLeftPill: View {
    let label: String
    let limitName: String
    let window: UsageReport.Window
    let reportedAt: Date
    let color: Color

    var body: some View {
        let left = max(0, min(100, 100 - window.usedPercent))
        // Lanes' own amber and red, as on the account page's usage bars.
        let tint = left <= 10 ? AnyShapeStyle(Theme.danger) : left <= 30 ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(color)
        Text(left < 0.5 ? "\(label) used up" : "\(label) \(Int(left.rounded()))% left")
            .font(.caption2.monospacedDigit())
            // Bold when low, so the warning doesn't rely on colour (an orange account looks orange anyway).
            .fontWeight(left <= 30 ? .semibold : .regular)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(tint.opacity(0.14))
                        Rectangle().fill(tint.opacity(0.38)).frame(width: geo.size.width * left / 100)
                    }
                }
            }
            .clipShape(Capsule())
            .opacity(Self.isOld(reportedAt) ? 0.55 : 1)
            .help(helpText(left: left))
    }

    private func helpText(left: Double) -> String {
        var text = left < 0.5 ? "\(limitName) used up" : "\(limitName): \(Int(left.rounded()))% left"
        if let resets = window.resetsAt { text += ", resets \(Self.when(resets))" }
        return text + ". " + Self.reported(reportedAt)
    }

    /// "Reported by Claude Code at 1:56 PM", with the day when it wasn't today.
    static func reported(_ date: Date) -> String {
        let label = ConversationDate.label(for: date)
        return "Reported by Claude Code \(Calendar.current.isDateInToday(date) ? "at \(label)" : label)."
    }

    /// Too old to go by without a second thought.
    static func isOld(_ date: Date) -> Bool { Date().timeIntervalSince(date) > 6 * 3600 }

    /// "3:40 PM" today, "Mon 9:00 AM" on another day.
    static func when(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

extension String {
    /// "146 saved…" stays; "one…" becomes "One…".
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }

    /// A program's own words among Lanes' sentences: with a full stop, when they end without one.
    var asSentence: String { last.map { ".?!…".contains($0) } == false ? self + "." : self }
}

extension URL {
    /// The folder's own name, for default session names.
    var folderName: String { lastPathComponent.isEmpty ? path : lastPathComponent }
}
