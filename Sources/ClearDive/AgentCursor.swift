import AppKit
import QuartzCore

/// The AI's own cursor. It glides to each place the AI acts on, so that a person can follow the work.
/// It is only a picture: clicks go through it, and the person's own pointer is not involved.
@MainActor
final class AgentCursor {
    enum Mood {
        case works
        /// For the model.
        case waits
        /// While the person has the mouse.
        case rests
    }

    /// Places in it are global points with the origin at the top left, as in events. Clear while the cursor is away.
    let stage = CALayer()
    /// The dark edge of the arrow, with the tip at its position, and the arrow itself.
    let cursor = drawing(black, 1.5), face = drawing(black, 1.5, fill: lime)
    let square = drawing(black, 1, fill: lime)
    private let panel: NSPanel
    private let reducesMotion: () -> Bool
    /// When the last glide is over.
    private var arrival = 0.0

    /// Tests pass a panel that never comes on screen.
    init(panel: NSPanel? = nil,
         reducesMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.panel = panel ?? Self.sheet()
        self.reducesMotion = reducesMotion
        let view = NSView()
        view.layer = CALayer()
        view.wantsLayer = true
        view.layer?.addSublayer(stage)
        self.panel.contentView = view

        (stage.anchorPoint, stage.isGeometryFlipped, stage.actions) = (.zero, true, ["position": NSNull(), "bounds": NSNull()])
        stage.sublayers = [square, cursor]
        cursor.addSublayer(face)
        (cursor.path, face.path, square.fillRule) = (Self.arrow, Self.arrow, .evenOdd)
        (stage.opacity, square.opacity) = (0, 0)
    }

    /// Returns when it has arrived. Throws when the step was called off on the way, so that nobody acts at the target.
    func glide(to point: CGPoint) async throws {
        cover(point)
        // Whole points keep its edges sharp.
        let target = CGPoint(x: point.x.rounded(), y: point.y.rounded())
        // When it was away it comes out of the notch.
        let start = stage.opacity > 0 ? cursor.position : CGPoint(x: stage.bounds.midX, y: stage.bounds.minY)
        let way = CGPoint(x: start.x - target.x, y: start.y - target.y), distance = hypot(way.x, way.y)
        let now = CACurrentMediaTime()
        fade(0.1) {
            stage.opacity = 1
            cursor.position = target
            guard distance > 0, !reducesMotion() else { return }
            let time = Self.time(for: distance)
            arrival = max(arrival, now + time)
            cursor.add(Self.glide(from: way, at: now, time), forKey: nil)
        }
        // A little less than the whole way, because macOS wakes it up that much too late.
        try await Task.sleep(for: .seconds(max(0, arrival - now) * 0.95), tolerance: .zero)
    }

    /// Its two colours change places when it cannot go on by itself.
    func show(_ mood: Mood) {
        (face.fillColor, face.strokeColor) = mood == .works ? (Self.lime, Self.black) : (Self.black, Self.lime)
        // The lime edge needs a dark one around it, or it would be lost on a white page.
        cursor.lineWidth = mood == .works ? 1.5 : 4
        cursor.opacity = mood == .rests ? 0.5 : 1
    }

    /// For the moment of the click: a square opens around the tip.
    func press() {
        square.position = cursor.position
        let open = CABasicAnimation(keyPath: "path")
        (open.fromValue, open.toValue) = (Self.box(10), Self.box(28))
        open.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        let clear = CAKeyframeAnimation(keyPath: "opacity")
        clear.values = [1, 1, 0]
        let both = CAAnimationGroup()
        both.animations = [open, clear]
        both.duration = 0.24
        square.add(both, forKey: "press")
    }

    func hide() {
        fade(0.12) {
            // A glide may have brought it back by then.
            CATransaction.setCompletionBlock { [self] in if stage.opacity == 0 { panel.orderOut(nil) } }
            stage.opacity = 0
        }
    }

    private func fade(_ seconds: TimeInterval, _ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(seconds)
        change()
        CATransaction.commit()
    }

    // MARK: Movement

    /// From 90 ms for a hop to 220 ms across the screen.
    static func time(for distance: CGFloat) -> TimeInterval { min(0.22, 0.09 + distance / 10_000) }

    /// As a hand moves: with the least jerk, which this timing meets to within one percent, and in a slight arc.
    /// It adds to a glide that is still under way, so a new target bends the way and never makes it jump.
    private static func glide(from offset: CGPoint, at start: CFTimeInterval, _ time: TimeInterval) -> CAAnimation {
        let way = CGMutablePath()
        way.move(to: offset)
        way.addQuadCurve(to: .zero, control: CGPoint(x: offset.x / 2, y: offset.y / 2 - abs(offset.x) * 0.08))
        let glide = CAKeyframeAnimation(keyPath: "position")
        glide.path = way
        glide.isAdditive = true
        glide.beginTime = start
        // Otherwise a picture made for the moment before the start shows it at the target.
        glide.fillMode = .backwards
        glide.duration = time
        glide.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.5, 1)
        glide.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        return glide
    }

    // MARK: Drawing

    /// It changes at once. Core Animation would animate everything by itself.
    final class Drawing: CAShapeLayer {
        override func action(forKey event: String) -> (any CAAction)? { nil }
    }

    private static let lime = CGColor(srgbRed: 0xC5 / 255, green: 0xF2 / 255, blue: 0x4A / 255, alpha: 1)
    private static let black = CGColor(srgbRed: 0x11 / 255, green: 0x11 / 255, blue: 0x10 / 255, alpha: 1)

    private static func drawing(_ stroke: CGColor, _ width: CGFloat, fill: CGColor? = nil) -> Drawing {
        let drawing = Drawing()
        (drawing.strokeColor, drawing.lineWidth, drawing.fillColor, drawing.contentsScale) = (stroke, width, fill, 2)
        return drawing
    }

    private static let arrow: CGPath = {
        let path = CGMutablePath()
        // The tip is at the origin. The quarters put both sides of the line on whole pixels.
        path.addLines(between: [(0, 0), (18.25, 6.25), (18.25, 10.25), (10.25, 10.25), (10.25, 18.25), (6.25, 18.25)]
            .map { CGPoint(x: $0, y: $1) })
        path.closeSubpath()
        return path
    }()

    /// Two squares with the lime between them, 2 points wide.
    private static func box(_ side: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for side in [side + 3, side - 3] { path.addRect(CGRect(x: -side / 2, y: -side / 2, width: side, height: side)) }
        return path
    }

    // MARK: Panel

    /// Clear, and above everything, full-screen apps included.
    static func sheet() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }

    /// Lays the panel over the screen that holds the point.
    private func cover(_ point: CGPoint) {
        guard let main = NSScreen.screens.first else { return }
        let screen = NSScreen.screens.first { Self.area(of: $0.frame, top: main.frame.maxY).contains(point) } ?? main
        panel.setFrame(screen.frame, display: false)
        stage.bounds = Self.area(of: screen.frame, top: main.frame.maxY)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// AppKit counts from the bottom of the main screen, events from its top.
    static func area(of frame: CGRect, top: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    }
}
