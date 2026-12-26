import SwiftUI
import AppKit

/// Claude at work: its mark, alive. Each ray draws in and reaches out in its own time while the whole
/// turns slowly. macOS moves it (Core Animation), so Lanes does no work for it.
///
/// The mark is Anthropic's, and shows that it's Claude at work. The licence doesn't cover it (README).
struct ClaudeSpark: View {
    var size: CGFloat = 14
    /// Waiting for something else: slower, and in grey.
    var resting = false
    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Sparkle(color: NSColor((resting ? Theme.inkSecondary : Theme.accent).resolve(in: environment)), moves: !reduceMotion, resting: resting)
            .frame(width: size, height: size).help(resting ? "Waiting" : "Working").accessibilityHidden(true)
    }
}

private struct Sparkle: NSViewRepresentable {
    let color: NSColor
    let moves: Bool
    let resting: Bool

    func makeNSView(context: Context) -> SparkView { SparkView() }
    func updateNSView(_ view: SparkView, context: Context) { view.set(color, moves: moves, resting: resting) }
}

final class SparkView: NSView {
    private let turning = CALayer()
    private let rays: [CAShapeLayer] = SparkView.shapes.map { _ in CAShapeLayer() }
    /// Fills the middle, where the rays only touch.
    private let heart = CAShapeLayer()
    private var moves = true, resting = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        rays.forEach(turning.addSublayer)
        turning.addSublayer(heart)
        layer?.addSublayer(turning)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func set(_ color: NSColor, moves: Bool, resting: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        (rays + [heart]).forEach { $0.fillColor = color.cgColor }
        CATransaction.commit()
        guard moves != self.moves || resting != self.resting else { return }
        (self.moves, self.resting) = (moves, resting)
        animate()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        turning.bounds = bounds
        turning.position = CGPoint(x: bounds.midX, y: bounds.midY)
        let reach = min(bounds.width, bounds.height) / 2
        heart.position = CGPoint(x: bounds.midX, y: bounds.midY)
        heart.path = CGPath(ellipseIn: CGRect(x: -reach * 0.27, y: -reach * 0.27, width: reach * 0.54, height: reach * 0.54), transform: nil)
        for (ray, shape) in zip(rays, Self.shapes) {
            let path = CGMutablePath()
            // From the middle out: a ray that draws in never leaves a hole there.
            path.move(to: .zero)
            for point in shape { path.addLine(to: CGPoint(x: point.0 * reach, y: point.1 * reach)) }
            path.closeSubpath()
            ray.path = path
            ray.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        CATransaction.commit()
    }

    /// Layers lose their animations when they leave a window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { animate() }
    }

    private func animate() {
        rays.forEach { $0.removeAllAnimations() }
        turning.removeAllAnimations()
        guard moves, window != nil else { return }
        let pace = resting ? 2.4 : 1.0
        for (index, ray) in rays.enumerated() {
            let breath = CAKeyframeAnimation(keyPath: "transform.scale")
            breath.values = [1, 0.68, 0.96, 0.78, 1]
            breath.keyTimes = [0, 0.3, 0.55, 0.78, 1]
            breath.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 4)
            // Different lengths, so the same picture never comes round.
            breath.duration = (1.5 + Double((index * 5) % 7) * 0.13) * pace
            breath.timeOffset = Double((index * 7) % 12) / 12 * breath.duration
            breath.repeatCount = .infinity
            ray.add(breath, forKey: "breath")
        }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = 11 * pace
        turn.repeatCount = .infinity
        turning.add(turn, forKey: "turn")
    }

    /// Its twelve rays, each from its foot round its tip, from the middle at a reach of 1.
    private static let shapes: [[(CGFloat, CGFloat)]] = [
        [(-0.25, 0.03), (-0.98, 0.07), (-0.98, -0.03), (-0.94, -0.05), (-0.34, -0.07), (-0.26, -0.07), (-0.25, -0.08)],
        [(-0.26, 0.26), (-0.73, 0.60), (-0.81, 0.61), (-0.87, 0.55), (-0.86, 0.48), (-0.82, 0.43), (-0.27, 0.05), (-0.25, 0.03)],
        [(-0.04, 0.23), (-0.07, 0.33), (-0.23, 0.63), (-0.36, 0.94), (-0.40, 0.97), (-0.48, 0.98), (-0.57, 0.88), (-0.55, 0.79), (-0.36, 0.46), (-0.26, 0.28), (-0.26, 0.26)],
        [(0.11, 0.29), (0.17, 0.63), (0.20, 0.87), (0.16, 0.93), (0.12, 0.95), (0.06, 0.91), (0.03, 0.84), (-0.03, 0.24), (-0.04, 0.23)],
        [(0.32, 0.12), (0.38, 0.23), (0.64, 0.58), (0.67, 0.67), (0.61, 0.76), (0.53, 0.76), (0.48, 0.72), (0.35, 0.58), (0.14, 0.31), (0.11, 0.29)],
        [(0.27, -0.06), (0.89, 0.08), (0.92, 0.15), (0.84, 0.21), (0.59, 0.17), (0.34, 0.11), (0.32, 0.12)],
        [(0.26, -0.16), (0.82, -0.28), (0.92, -0.23), (0.89, -0.14), (0.82, -0.10), (0.58, -0.08), (0.38, -0.08), (0.28, -0.07), (0.27, -0.06)],
        [(0.26, -0.34), (0.50, -0.54), (0.65, -0.65), (0.71, -0.58), (0.35, -0.25), (0.26, -0.16)],
        [(0.05, -0.33), (0.25, -0.64), (0.38, -0.81), (0.43, -0.82), (0.48, -0.80), (0.48, -0.70), (0.26, -0.36), (0.26, -0.34)],
        [(-0.06, -0.27), (-0.09, -0.49), (-0.17, -0.87), (-0.15, -0.93), (-0.10, -0.97), (-0.04, -0.95), (0.04, -0.34), (0.05, -0.33)],
        [(-0.17, -0.20), (-0.58, -0.74), (-0.59, -0.79), (-0.54, -0.83), (-0.36, -0.66), (-0.08, -0.28), (-0.06, -0.27)],
        [(-0.25, -0.08), (-0.63, -0.32), (-0.79, -0.42), (-0.82, -0.50), (-0.78, -0.54), (-0.68, -0.53), (-0.19, -0.20), (-0.17, -0.20)],
    ]
}

/// Words with light passing over them, as Claude Code's own while it works.
struct ShimmerText: View {
    let text: String
    var size: CGFloat = 13
    /// Another agent's words have its own colour: clay is Claude's.
    var tint = Theme.accent
    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            Text(text).font(.system(size: size, weight: .medium)).foregroundStyle(tint).lineLimit(1)
        } else {
            Shimmer(text: text, size: size, color: NSColor(tint.resolve(in: environment)), light: NSColor(Theme.ink.resolve(in: environment))).fixedSize()
                .accessibilityElement().accessibilityLabel(text)
        }
    }
}

private struct Shimmer: NSViewRepresentable {
    let text: String
    let size: CGFloat
    let color: NSColor
    let light: NSColor

    func makeNSView(context: Context) -> ShimmerView { ShimmerView() }
    func updateNSView(_ view: ShimmerView, context: Context) { view.set(text, size: size, color: color, light: light) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ShimmerView, context: Context) -> CGSize? { nsView.intrinsicContentSize }
}

final class ShimmerView: NSView {
    private let glow = CAGradientLayer()
    private let words = CATextLayer()
    private var shown = NSAttributedString()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        glow.startPoint = CGPoint(x: 0, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 0.5)
        glow.mask = words
        layer?.addSublayer(glow)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize {
        let size = shown.size()
        return NSSize(width: ceil(size.width) + 1, height: ceil(size.height))
    }

    func set(_ text: String, size: CGFloat, color: NSColor, light: NSColor) {
        let next = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.black])
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let between = color.blended(withFraction: 0.55, of: light) ?? light
        glow.colors = [color.cgColor, color.cgColor, between.cgColor, color.cgColor, color.cgColor]
        glow.locations = [0, 0.35, 0.5, 0.65, 1]
        if next != shown {
            shown = next
            words.string = next
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = bounds
        words.frame = bounds
        words.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
        guard window != nil else { return }
        let pass = CABasicAnimation(keyPath: "locations")
        pass.fromValue = [-0.9, -0.55, -0.4, -0.25, 0.1]
        pass.toValue = [0.9, 1.25, 1.4, 1.55, 1.9]
        pass.duration = 2.2
        pass.repeatCount = .infinity
        glow.add(pass, forKey: "pass")
    }
}
