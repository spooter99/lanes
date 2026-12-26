import SwiftUI
import AppKit
import LanesCore

/// The mark of the agent at work, in one colour: beside a name, in a list, in the model selector.
///
/// The marks are their makers' trademarks, here only to say which agent it is (docs/LICENCES.md).
struct MakerMark: View {
    let maker: Maker
    var size: CGFloat = 14
    /// Nothing beside it says the agent's name, so the mark does.
    var speaks = false

    var body: some View {
        MakerShape(maker: maker).fill(maker.tint, style: FillStyle(eoFill: true))
            .frame(width: size, height: size)
            .accessibilityElement().accessibilityLabel(maker.name).accessibilityHidden(!speaks)
    }

    /// For a Mac menu, which shows pictures only: a template, in the menu's own colour.
    static func image(_ maker: Maker, size: CGFloat = 14) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            let path = NSBezierPath(cgPath: MakerShape(maker: maker).path(in: rect).cgPath)
            path.windingRule = .evenOdd
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = maker.name
        return image
    }
}

/// Another maker's mark while its agent works: it breathes. macOS moves it (Core Animation), so Lanes does no work for it.
struct MakerPulse: View {
    let maker: Maker
    let size: CGFloat
    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Breathing(maker: maker, color: NSColor(maker.tint.resolve(in: environment)), moves: !reduceMotion)
            .frame(width: size, height: size)
            .accessibilityElement().accessibilityLabel(maker.name)
    }

    private struct Breathing: NSViewRepresentable {
        let maker: Maker
        let color: NSColor
        let moves: Bool

        func makeNSView(context: Context) -> BreathingMark { BreathingMark() }
        func updateNSView(_ view: BreathingMark, context: Context) { view.set(maker, color, moves: moves) }
    }
}

final class BreathingMark: NSView {
    private let mark = CAShapeLayer()
    private var maker: Maker?
    private var moves = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        mark.fillRule = .evenOdd
        layer?.addSublayer(mark)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func set(_ maker: Maker, _ color: NSColor, moves: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mark.fillColor = color.cgColor
        CATransaction.commit()
        if maker != self.maker { self.maker = maker; needsLayout = true }
        if moves != self.moves { self.moves = moves; breathe() }
    }

    override func layout() {
        super.layout()
        guard let maker else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mark.frame = bounds
        // The drawing goes down the page, and a layer's own way is up.
        var flip = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
        mark.path = MakerShape(maker: maker).path(in: CGRect(origin: .zero, size: bounds.size)).cgPath.copy(using: &flip)
        CATransaction.commit()
    }

    /// Layers lose their animations when they leave a window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { breathe() }
    }

    private func breathe() {
        mark.removeAllAnimations()
        guard moves, window != nil else { return }
        for (key, least) in [("opacity", 0.45), ("transform.scale", 0.92)] {
            let breath = CABasicAnimation(keyPath: key)
            (breath.fromValue, breath.toValue) = (1, least)
            breath.duration = 0.9
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            mark.add(breath, forKey: key)
        }
    }
}

/// The mark on a small rounded square of its own colour, for lists.
struct MakerBadge: View {
    let maker: Maker
    var size: CGFloat = 24

    var body: some View {
        MakerMark(maker: maker, size: (size * 0.58).rounded())
            .frame(width: size, height: size)
            .background(maker.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

extension Maker {
    /// The agent's own colour, for its mark and its name. Calm, readable as small text on every surface,
    /// and never one that means something else: an account, all's well, needs you, on another computer.
    var tint: Theme.Adaptive {
        switch self {
        case .claude: Self.tint(0xAD4E2C, 0xD97757, purple: (0x6B46E5, 0xA98CFF), matrix: Theme.matrixGreen, strong: (0x8F3D20, 0xF0A588))
        case .codex: Self.tint(0x1F7079, 0x74C2CA, matrix: 0x00CFA0, strong: (0x0F5058, 0xA8E2E8))
        case .grok: Self.tint(0x924A72, 0xD999BB, matrix: 0xBDF5B0, strong: (0x6E3052, 0xF0C4DB))
        case .google: Self.tint(0x5856B6, 0xA3A3F2, purple: (0x3F5C92, 0xB7CBF2), matrix: 0x7ADFD8, strong: (0x3E3C93, 0xCBCBFF))
        }
    }

    private static func tint(_ light: UInt32, _ dark: UInt32, purple: (UInt32, UInt32)? = nil, matrix: UInt32, strong: (UInt32, UInt32)) -> Theme.Adaptive {
        Theme.Adaptive(light: Color(hex: light), dark: Color(hex: dark), purpleLight: purple.map { Color(hex: $0.0) }, purpleDark: purple.map { Color(hex: $0.1) },
                       matrix: Color(hex: matrix), strong: (Color(hex: strong.0), Color(hex: strong.1), Color(hex: matrix)))
    }
}

/// The marks' outlines, from Lobe Icons (MIT, docs/LICENCES.md). Fill them even-odd.
struct MakerShape: Shape {
    let maker: Maker

    func path(in rect: CGRect) -> Path {
        // Each sits in a square of 24. Sized by eye, so that they look as large as each other.
        let scale = min(rect.width, rect.height) / 24 * look
        return Self.outlines[maker]!.applying(CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: scale, y: scale).translatedBy(x: -12, y: -12))
    }

    private var look: CGFloat {
        switch maker {
        case .claude, .codex: 0.96
        case .grok: 1.1
        case .google: 1.04
        }
    }

    private static let outlines = Dictionary(uniqueKeysWithValues: Maker.allCases.map { ($0, read(drawing($0))) })

    /// M, L, C and Z with absolute points, as SVG has them.
    private static func read(_ drawing: String) -> Path {
        var path = Path(), numbers: [CGFloat] = [], step: Character?
        func point(_ at: Int) -> CGPoint { CGPoint(x: numbers[at], y: numbers[at + 1]) }
        func draw() {
            switch step {
            case "M": path.move(to: point(0))
            case "L": path.addLine(to: point(0))
            case "C": path.addCurve(to: point(4), control1: point(0), control2: point(2))
            case "Z": path.closeSubpath()
            default: break
            }
            numbers = []
        }
        for part in drawing.split(separator: " ") {
            let letter = part.first.flatMap { $0.isLetter ? $0 : nil }
            if let letter { draw(); step = letter }
            if let number = Double(letter == nil ? part : part.dropFirst()) { numbers.append(CGFloat(number)) }
        }
        draw()
        return path
    }

    private static func drawing(_ maker: Maker) -> String {
        switch maker {
        case .claude: """
        M4.71 15.96 L9.43 13.31 L9.51 13.08 L9.43 12.95 L9.2 12.95 L8.41 12.9 L5.71 12.83 L3.37 12.73 L1.11 12.61 L0.54 12.49 L0 11.78 L0.06 11.43 L0.54 11.11 L1.22 11.17 L2.74 \
        11.27 L5.02 11.43 L6.67 11.53 L9.12 11.78 L9.51 11.78 L9.56 11.63 L9.43 11.53 L9.33 11.43 L6.97 9.84 L4.42 8.15 L3.08 7.18 L2.36 6.69 L1.99 6.22 L1.83 5.22 L2.49 4.49 \
        L3.37 4.55 L3.6 4.61 L4.49 5.3 L6.4 6.78 L8.89 8.61 L9.25 8.91 L9.4 8.81 L9.42 8.74 L9.25 8.46 L7.9 6.02 L6.45 3.53 L5.81 2.5 L5.64 1.88 C5.57 1.64 5.54 1.39 5.53 1.15 \
        L6.28 0.13 L6.7 0 L7.69 0.13 L8.11 0.5 L8.73 1.91 L9.73 4.14 L11.29 7.17 L11.74 8.07 L11.99 8.9 L12.08 9.16 L12.24 9.16 L12.24 9.01 L12.36 7.3 L12.6 5.21 L12.83 2.51 \
        L12.91 1.75 L13.29 0.84 L14.03 0.35 L14.62 0.63 L15.1 1.32 L15.03 1.76 L14.75 3.61 L14.19 6.51 L13.82 8.46 L14.03 8.46 L14.28 8.21 L15.26 6.91 L16.91 4.84 L17.64 4.02 \
        L18.5 3.12 L19.04 2.69 L20.08 2.69 L20.84 3.82 L20.5 4.98 L19.43 6.33 L18.55 7.47 L17.29 9.17 L16.5 10.53 L16.57 10.64 L16.76 10.62 L19.61 10.02 L21.16 9.74 L23 9.42 \
        L23.83 9.81 L23.92 10.21 L23.59 11.01 L21.62 11.5 L19.32 11.96 L15.88 12.77 L15.83 12.8 L15.88 12.86 L17.43 13.01 L18.09 13.05 L19.72 13.05 L22.74 13.27 L23.53 13.79 L24 \
        14.43 L23.92 14.92 L22.71 15.54 L21.07 15.15 L17.24 14.24 L15.93 13.91 L15.74 13.91 L15.74 14.02 L16.84 15.09 L18.84 16.9 L21.35 19.23 L21.48 19.8 L21.16 20.26 L20.82 \
        20.21 L18.61 18.55 L17.76 17.81 L15.83 16.19 L15.71 16.19 L15.71 16.36 L16.15 17.01 L18.5 20.53 L18.62 21.61 L18.45 21.96 L17.84 22.17 L17.17 22.05 L15.8 20.13 L14.38 \
        17.96 L13.24 16.02 L13.1 16.1 L12.43 23.35 L12.11 23.72 L11.38 24 L10.77 23.54 L10.45 22.79 L10.77 21.32 L11.16 19.39 L11.48 17.86 L11.76 15.96 L11.93 15.33 L11.92 15.29 \
        L11.78 15.31 L10.35 17.27 L8.17 20.22 L6.44 22.06 L6.03 22.23 L5.31 21.86 L5.38 21.2 L5.78 20.61 L8.17 17.57 L9.61 15.69 L10.54 14.6 L10.53 14.44 L10.47 14.44 L4.13 18.56 \
        L3 18.71 L2.51 18.25 L2.58 17.5 L2.81 17.26 L4.71 15.95 L4.71 15.96 Z
        """
        case .codex: """
        M9.21 8.66 L9.21 6.4 C9.21 6.21 9.28 6.06 9.44 5.97 L13.99 3.35 C14.61 3 15.34 2.83 16.1 2.83 C18.96 2.83 20.77 5.04 20.77 7.4 C20.77 7.56 20.77 7.75 20.74 7.94 L16.03 \
        5.18 C15.77 5.02 15.44 5.02 15.17 5.18 L9.2 8.66 Z M19.81 17.46 L19.81 12.06 C19.81 11.73 19.67 11.49 19.39 11.32 L13.42 7.85 L15.37 6.73 C15.51 6.64 15.7 6.64 15.84 6.73 \
        L20.38 9.35 C21.69 10.11 22.57 11.73 22.57 13.3 C22.57 15.11 21.5 16.77 19.81 17.46 Z M7.8 12.7 L5.85 11.56 C5.68 11.47 5.61 11.32 5.61 11.13 L5.61 5.9 C5.61 3.35 7.56 \
        1.43 10.2 1.43 C11.2 1.43 12.13 1.76 12.92 2.35 L8.23 5.07 C7.95 5.23 7.8 5.47 7.8 5.8 L7.8 12.7 Z M12 15.13 L9.21 13.56 L9.21 10.23 L12 8.66 L14.79 10.23 L14.79 13.56 \
        L12 15.13 Z M13.8 22.36 C12.8 22.36 11.87 22.03 11.08 21.43 L15.77 18.72 C16.05 18.55 16.2 18.32 16.2 17.98 L16.2 11.08 L18.17 12.23 C18.34 12.32 18.41 12.46 18.41 12.65 \
        L18.41 17.89 C18.41 20.43 16.44 22.36 13.8 22.36 Z M8.16 17.05 L3.61 14.44 C2.31 13.68 1.43 12.06 1.43 10.49 C1.42 8.67 2.52 7.02 4.21 6.33 L4.21 11.75 C4.21 12.08 4.35 \
        12.32 4.64 12.49 L10.59 15.94 L8.64 17.05 C8.49 17.15 8.3 17.15 8.16 17.05 Z M7.9 20.95 C5.21 20.95 3.23 18.93 3.23 16.44 C3.23 16.25 3.26 16.06 3.28 15.87 L7.97 18.58 \
        C8.25 18.74 8.54 18.74 8.82 18.58 L14.79 15.13 L14.79 17.39 C14.79 17.58 14.72 17.72 14.56 17.82 L10.01 20.43 C9.39 20.79 8.66 20.95 7.9 20.95 Z M13.8 23.78 C16.62 23.79 \
        19.06 21.8 19.62 19.03 C22.29 18.34 24 15.84 24 13.3 C24 11.63 23.29 10.01 22 8.85 C22.12 8.35 22.19 7.85 22.19 7.35 C22.19 3.95 19.43 1.4 16.25 1.4 C15.6 1.4 14.99 1.5 \
        14.37 1.71 C13.26 0.62 11.76 0.01 10.21 0 C7.38 0 4.94 1.99 4.38 4.76 C1.71 5.45 0 7.95 0 10.49 C0 12.16 0.71 13.77 2 14.94 C1.88 15.44 1.81 15.94 1.81 16.44 C1.81 19.84 \
        4.57 22.38 7.75 22.38 C8.4 22.38 9.01 22.29 9.63 22.07 C10.74 23.17 12.24 23.78 13.8 23.79 Z
        """
        case .grok: """
        M9.27 15.29 L17.25 9.39 C17.64 9.1 18.2 9.22 18.38 9.66 C19.36 12.03 18.93 14.88 16.97 16.83 C15.02 18.79 12.31 19.22 9.83 18.24 L7.11 19.5 C11 22.16 15.73 21.5 18.68 \
        18.54 C21.02 16.2 21.74 13.01 21.06 10.12 L21.07 10.13 C20.09 5.9 21.31 4.21 23.82 0.75 C23.88 0.67 23.94 0.58 24 0.5 L20.7 3.81 L20.7 3.8 L9.27 15.29 M7.62 16.72 C4.83 \
        14.05 5.31 9.92 7.69 7.54 C9.46 5.78 12.34 5.06 14.86 6.11 L17.56 4.86 C17 4.45 16.39 4.11 15.74 3.86 C12.39 2.49 8.54 3.27 5.98 5.83 C3.45 8.37 2.65 12.27 4.02 15.59 \
        C5.04 18.08 3.37 19.84 1.68 21.62 C1.08 22.25 0.48 22.88 0 23.54 L7.62 16.73
        """
        case .google: """
        M20.62 10.84 C18.95 10.13 17.44 9.11 16.17 7.83 C14.39 6.05 13.12 3.82 12.49 1.38 C12.43 1.16 12.23 1 12 1 C11.77 1 11.57 1.16 11.51 1.38 C10.88 3.82 9.61 6.05 7.83 7.83 \
        C6.56 9.11 5.05 10.13 3.38 10.84 C2.73 11.12 2.07 11.34 1.38 11.51 C1.16 11.57 1 11.77 1 12 C1 12.23 1.16 12.43 1.38 12.49 C2.07 12.66 2.73 12.89 3.38 13.17 C5.05 13.87 \
        6.56 14.89 7.83 16.17 C9.61 17.95 10.88 20.18 11.51 22.62 C11.57 22.84 11.77 23 12 23 C12.23 23 12.43 22.84 12.49 22.62 C12.66 21.93 12.88 21.27 13.16 20.62 C13.87 18.95 \
        14.89 17.44 16.17 16.17 C17.95 14.39 20.18 13.12 22.62 12.49 C22.84 12.43 23 12.23 23 12 C23 11.77 22.84 11.57 22.62 11.51 C21.93 11.34 21.26 11.11 20.62 10.83 Z
        """
        }
    }
}
