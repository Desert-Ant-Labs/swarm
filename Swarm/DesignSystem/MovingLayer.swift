import SwiftUI
import DesertAntUI

/// A small mark that keeps moving, drawn by Core Animation. The system's render server turns it,
/// so the app does nothing per frame. The same motion in SwiftUI, from a `TimelineView` or a
/// repeating animation, made the Mac lay out the whole window for every frame: one ring kept two
/// thirds of a core busy all day.
struct MovingLayer {
    let drawing: Drawing
    var color = Color.secondary
    /// Of the ring's stroke.
    var lineWidth: CGFloat = 1.6
    var running = true
    /// Read so a new appearance draws the color again.
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Drawing {
        /// A thin arc turning once a second.
        case ring
        /// A dot that fades and comes back.
        case pulse
        /// The Desert Ant mark's cells lit in turn, one lap in 1.54s, like the brand's `chase` loader.
        case mark
    }

    fileprivate func update(_ view: LayerView, in environment: EnvironmentValues) {
        view.show(color.resolve(in: environment).cgColor, running: running, reduceMotion: reduceMotion)
    }
}

/// Thirty frames a second is smooth at this size, and spares a 120Hz screen the rest.
private let frameRate = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)

private extension CAAnimation {
    /// Repeats forever, in step with every other mark: the start is a whole number of laps on the
    /// clock they share, so one that comes back goes on where it would have been.
    func loop(every lap: CFTimeInterval, after delay: CFTimeInterval = 0) -> CAAnimation {
        beginTime = max((CACurrentMediaTime() / lap).rounded(.down) - 1, 0) * lap + delay
        repeatCount = .infinity
        isRemovedOnCompletion = false
        preferredFrameRateRange = frameRate
        return self
    }
}

/// The view a drawing lives in: lays its shapes out for the size it gets and starts or stops them.
private final class LayerView: PlatformView {
    private let drawing: MovingLayer.Drawing
    private let root = CALayer()
    private let shapes: [CAShapeLayer]
    private let lineWidth: CGFloat
    private var color: CGColor?
    private var moving: (running: Bool, reduceMotion: Bool)?
    private var laidOut = CGSize.zero

    init(_ mark: MovingLayer) {
        drawing = mark.drawing
        lineWidth = mark.lineWidth
        let count = switch drawing {
        case .ring: 2
        case .pulse: 1
        case .mark: DA.MarkGeometry.cells.count
        }
        shapes = (0..<count).map { _ in CAShapeLayer() }
        super.init(frame: .zero)
        #if os(macOS)
        wantsLayer = true
        layer?.addSublayer(root)
        // The top is up on both platforms, so one set of shapes and one direction does for both.
        root.isGeometryFlipped = true
        #else
        isUserInteractionEnabled = false
        layer.addSublayer(root)
        #endif
        shapes.forEach(root.addSublayer)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ color: CGColor, running: Bool, reduceMotion: Bool) {
        if color != self.color {
            self.color = color
            still { paint(color) }
        }
        if moving?.running != running || moving?.reduceMotion != reduceMotion {
            moving = (running, reduceMotion)
            shapes.forEach { $0.removeAllAnimations() }
            if running { move(reduceMotion: reduceMotion) }
        }
    }

    #if os(macOS)
    override func layout() {
        super.layout()
        arrange(scale: window?.backingScaleFactor ?? 2)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        arrange(scale: traitCollection.displayScale)
    }
    #endif

    /// Changes layers without the fade Core Animation adds to every change.
    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private func arrange(scale: CGFloat) {
        guard bounds.size != laidOut || shapes[0].contentsScale != scale else { return }
        laidOut = bounds.size
        still {
            root.frame = bounds
            for shape in shapes {
                shape.contentsScale = scale
                shape.frame = root.bounds
            }
            switch drawing {
            case .ring:
                let circle = CGPath(ellipseIn: root.bounds, transform: nil)
                for shape in shapes {
                    shape.path = circle
                    shape.lineWidth = lineWidth
                    shape.fillColor = nil
                }
                shapes[1].strokeEnd = 0.28
                shapes[1].lineCap = .round
            case .pulse:
                shapes[0].path = CGPath(ellipseIn: root.bounds, transform: nil)
            case .mark:
                let cells = DA.MarkGeometry.cells
                let box = cells.dropFirst().reduce(cells[0]) { $0.union($1) }
                let fit = CGAffineTransform(scaleX: bounds.width / box.width, y: bounds.height / box.height)
                    .translatedBy(x: -box.minX, y: -box.minY)
                for (shape, cell) in zip(shapes, cells) { shape.path = CGPath(rect: cell.applying(fit), transform: nil) }
            }
        }
    }

    private func paint(_ color: CGColor) {
        switch drawing {
        case .ring:
            shapes[0].strokeColor = color.copy(alpha: color.alpha * 0.18)
            shapes[1].strokeColor = color
        case .pulse, .mark:
            shapes.forEach { $0.fillColor = color }
        }
    }

    private func move(reduceMotion: Bool) {
        switch drawing {
        case .ring:
            guard !reduceMotion else { return }
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = 2 * Double.pi
            turn.duration = 1
            shapes[1].add(turn.loop(every: 1), forKey: "turn")
        case .pulse:
            guard !reduceMotion else { return }
            shapes[0].add(fade(from: 1, to: 0.55, over: 1.1), forKey: "pulse")
        case .mark where reduceMotion:
            for shape in shapes { shape.add(fade(from: 0.45, to: 0.8, over: 1.2), forKey: "pulse") }
        case .mark:
            for (shape, delay) in zip(shapes, Self.delays) {
                let light = CAKeyframeAnimation(keyPath: "opacity")
                light.values = [0.22, 1, 0.22, 0.22]
                light.keyTimes = [0, 0.08, 0.4, 1]
                light.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 3)
                light.duration = Self.lap
                shape.add(light.loop(every: Self.lap, after: delay - Self.lap), forKey: "chase")
            }
        }
    }

    private func fade(from: Double, to: Double, over seconds: Double) -> CAAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = to
        fade.duration = seconds
        fade.autoreverses = true
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return fade.loop(every: seconds * 2)
    }

    private static let lap = 1.54
    /// When each cell lights, in seconds into the lap: the brand loader's delays.
    private static let delays = [0.66, 0, 1.32, 0.22, 1.10, 0.44, 0.88]
}

#if os(macOS)
private typealias PlatformView = NSView

extension MovingLayer: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { LayerView(self) }
    func updateNSView(_ view: NSView, context: Context) { (view as? LayerView).map { update($0, in: context.environment) } }
}
#else
private typealias PlatformView = UIView

extension MovingLayer: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { LayerView(self) }
    func updateUIView(_ view: UIView, context: Context) { (view as? LayerView).map { update($0, in: context.environment) } }
}
#endif
