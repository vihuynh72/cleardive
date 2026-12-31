import AppKit
import QuartzCore

/// The AI's own cursor. It glides to each place the AI acts on, so that a person can follow the work.
/// It is only a picture: clicks go through it, and the person's own pointer is not involved.
@MainActor
final class AgentCursor {
    /// Places in it are global points with the origin at the top left, as in events. Clear while the cursor is away.
    let stage = CALayer()
    /// Half clear while it is at rest.
    let cursor = CALayer()
    let grid = CALayer()
    private let ring = shape(square(48))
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

        stage.anchorPoint = .zero
        stage.isGeometryFlipped = true
        stage.sublayers = [ring, cursor]
        cursor.sublayers = [grid, Self.shape(Self.arrow)]
        for layer in [stage, ring, grid] { layer.opacity = 0 }
        // Core Animation would animate these by itself.
        for layer in [stage, ring, cursor] { layer.actions = ["position": NSNull(), "bounds": NSNull()] }
        ring.lineWidth = 1
        fillGrid()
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
            (stage.opacity, cursor.opacity) = (1, 1)
            cursor.position = target
            guard distance > 0, !reducesMotion() else { return }
            let time = Self.time(for: distance)
            arrival = max(arrival, now + time)
            cursor.add(Self.glide(from: way, at: now, time), forKey: nil)
        }
        // A little less than the whole way, because macOS wakes it up that much too late.
        try await Task.sleep(for: .seconds(max(0, arrival - now) * 0.95), tolerance: .zero)
    }

    /// For the moment of the click: a square opens around the tip.
    func press() {
        ring.position = cursor.position
        let open = CABasicAnimation(keyPath: "path")
        open.fromValue = Self.square(10)
        open.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        let clear = CAKeyframeAnimation(keyPath: "opacity")
        clear.values = [1, 1, 0]
        let both = CAAnimationGroup()
        both.animations = [open, clear]
        both.duration = 0.3
        ring.add(both, forKey: "press")
    }

    /// While the AI is being waited for, a lime cell goes round in a small grid beside the arrow.
    func think(_ on: Bool) {
        guard on != (grid.opacity > 0) else { return }
        fade(0.12) {
            grid.opacity = on ? 1 : 0
            if on { cursor.opacity = 1 }
        }
        for (cell, colors) in zip(grid.sublayers ?? [], Self.cellColors) {
            // Hidden cells would go on costing something.
            guard on else { cell.removeAllAnimations(); continue }
            let steps = CAKeyframeAnimation(keyPath: "backgroundColor")
            steps.values = colors
            steps.calculationMode = .discrete
            steps.duration = 0.09 * Double(colors.count)
            steps.repeatCount = .infinity
            cell.add(steps, forKey: "think")
        }
    }

    /// The person has taken over. It stays where it is, at rest, until the next glide or thought.
    func stepBack() {
        think(false)
        fade(0.2) { cursor.opacity = 0.45 }
    }

    func hide() {
        think(false)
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

    static let lime = rgb(0xC5F24A)
    private static let black = rgb(0x111110), dark = rgb(0x1E1E1B)

    private static let arrow: CGPath = {
        let path = CGMutablePath()
        // The tip is at the origin. The quarters put both sides of the line on whole pixels.
        path.addLines(between: [(0, 0), (18.25, 6.25), (18.25, 10.25), (10.25, 10.25), (10.25, 18.25), (6.25, 18.25)]
            .map { CGPoint(x: $0, y: $1) })
        path.closeSubpath()
        return path
    }()

    private static func square(_ side: CGFloat) -> CGPath {
        let box = CGRect(x: -side / 2, y: -side / 2, width: side, height: side), path = CGMutablePath()
        path.addRects([box, box.insetBy(dx: 3, dy: 3)])
        return path
    }

    /// Lime, with a black line around it that keeps it visible on any page.
    private static func shape(_ path: CGPath) -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.path = path
        shape.fillRule = .evenOdd
        shape.fillColor = lime
        shape.strokeColor = black
        shape.lineWidth = 1.5
        shape.contentsScale = 2
        return shape
    }

    /// Three by three cells in the corner of the arrow.
    private func fillGrid() {
        grid.frame = CGRect(x: 13, y: 13, width: 13, height: 13)
        grid.backgroundColor = Self.black
        for (index, colors) in Self.cellColors.enumerated() {
            let cell = CALayer()
            cell.frame = CGRect(x: 1 + index % 3 * 4, y: 1 + index / 3 * 4, width: 3, height: 3)
            cell.backgroundColor = colors[0]
            grid.addSublayer(cell)
        }
    }

    /// What each of the nine cells shows, step by step. The lime cell goes round the middle and leaves a trail.
    static let cellColors: [[CGColor]] = (0..<9).map { cell in
        let trail = [lime, rgb(0x7F9A34), rgb(0x525C2E), rgb(0x34362C), dark, dark, dark, dark]
        guard let place = [0, 1, 2, 5, 8, 7, 6, 3].firstIndex(of: cell) else { return trail.map { _ in dark } }
        return trail.indices.map { step in trail[(step - place + trail.count) % trail.count] }
    }

    private static func rgb(_ hex: Int) -> CGColor {
        let parts = [16, 8, 0].map { CGFloat(hex >> $0 & 0xFF) / 255 }
        return CGColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: 1)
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
