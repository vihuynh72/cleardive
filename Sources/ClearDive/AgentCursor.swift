import AppKit
import Combine
import SwiftUI

/// The AI's own cursor: the lower right corner of the notch, which leaves it to go to work. It turns into an arrow on its way
/// out, glides to each place the AI acts on, so that a person can follow the work, and comes home when that is over.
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

    /// Places in it are global points with the origin at the top left, as in events.
    let stage = CALayer()
    /// The dark edge of the arrow, with the tip at its position, and the arrow itself. It is clear while the notch has it.
    let cursor = drawing(black, 1.5), face = drawing(black, 1.5, fill: lime)
    let square = drawing(black, 1, fill: lime)
    /// What it pulls behind it, the lime on the dark.
    let line = [drawing(black, 4), drawing(lime, 2)]

    private let notch: NotchModel
    private let panel: NSPanel
    private let reducesMotion: () -> Bool, clock: () -> TimeInterval
    private var ways: [Way] = []
    /// How much of an arrow it is at a time, from 0 to 1.
    private var form: (TimeInterval) -> Double = { _ in 0 }
    /// When it was at the place where its line ends at a time. Without a line that is the same time.
    private var tail: (TimeInterval) -> TimeInterval = { $0 }
    private var trip: Task<Void, Error>?
    private var watch: AnyCancellable?

    /// Tests pass a panel that never comes on screen, and a clock of their own.
    init(notch: NotchModel, panel: NSPanel? = nil, clock: @escaping () -> TimeInterval = CACurrentMediaTime,
         reducesMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        (self.notch, self.panel, self.clock, self.reducesMotion) = (notch, panel ?? Self.sheet(), clock, reducesMotion)
        let view = NSView()
        view.layer = CALayer()
        view.wantsLayer = true
        view.layer?.addSublayer(stage)
        self.panel.contentView = view

        (stage.anchorPoint, stage.isGeometryFlipped, stage.actions) = (.zero, true, ["position": NSNull(), "bounds": NSNull()])
        stage.sublayers = line + [square, cursor]
        cursor.addSublayer(face)
        (cursor.opacity, square.opacity, square.fillRule) = (0, 0, .evenOdd)
        watch = notch.$state.sink { [weak self] state in
            switch state {
            case .stopped: self?.vanish()
            // It is the question mark there, or the Return key.
            case .asking, .typing: self?.comeHome()
            default: break
            }
        }
    }

    /// Before the work, because a panel takes a moment to come on screen.
    func getReady() { cover(notch.corner.origin) }

    /// Returns when it has arrived. Throws when the step was called off on the way, so that nobody acts at the target.
    func glide(to point: CGPoint) async throws {
        // After a stop nobody would bring it home any more.
        try Task.checkCancellation()
        trip?.cancel()
        // Whole points keep its edges sharp.
        let arrival = fly(to: CGPoint(x: point.x.rounded(), y: point.y.rounded()))
        // A little less than the whole way, because macOS wakes it up that much too late.
        try await Task.sleep(for: .seconds(max(0, arrival - clock()) * 0.95), tolerance: .zero)
    }

    /// The work is over, or waits for an answer. It leaves a turn later, when the notch knows how large it is from now on.
    func comeHome() {
        trip?.cancel()
        trip = Task { [weak self] in
            guard let self else { return }
            if notch.isCornerOut {
                show(.works)
                let arrival = fly(to: notch.corner.origin, isHome: true)
                while clock() < arrival { try await Task.sleep(for: .seconds(arrival - clock()), tolerance: .zero) }
                notch.isCornerOut = false
                // From here on the notch draws it, and lies above it. Gone any sooner, it could leave a hole for one picture.
                try await Task.sleep(for: .milliseconds(20), tolerance: .zero)
            }
            cursor.opacity = 0
            // Until the end of its line is home too.
            try await Task.sleep(for: .milliseconds(150))
            panel.orderOut(nil)
        }
    }

    /// Somebody said stop. The end of the work takes the panel away.
    private func vanish() {
        guard notch.isCornerOut else { return }
        notch.isCornerOut = false
        for layer in [cursor, face, square] + line { layer.removeAllAnimations() }
        (cursor.opacity, ways, form, tail) = (0, [], { _ in 0 }, { $0 })
    }

    /// Its two colours change places when it cannot go on by itself.
    func show(_ mood: Mood) {
        guard notch.isCornerOut else { return }
        (face.fillColor, face.strokeColor) = mood == .works ? (Self.lime, Self.black) : (Self.black, Self.lime)
        // The lime edge needs a dark one around it, or it would be lost on a white page.
        cursor.lineWidth = mood == .works ? 1.5 : 4
        cursor.opacity = mood == .rests ? 0.5 : 1
    }

    /// For the moment of the click: a square opens around the tip.
    func press() {
        guard notch.isCornerOut else { return }
        let now = clock(), isStill = reducesMotion()
        square.position = cursor.position
        play("path", on: [square], from: now, to: now + 0.24) { Self.box(isStill ? 26 : 10 + 18 * Self.opening.value(at: ($0 - now) / 0.24)) }
        play("opacity", on: [square], from: now, to: now + 0.24) { min(1, 2 - ($0 - now) / 0.12) }
    }

    /// Before something that cannot be undone a square closes in on the place, for as long as it can still be stopped.
    func closeIn(for time: Duration) async throws {
        let now = clock(), seconds = time / .seconds(1), isStill = reducesMotion()
        square.position = cursor.position
        if notch.isCornerOut {
            play("path", on: [square], from: now, to: now + seconds) { Self.box(isStill ? 43 : 60 - 34 * ($0 - now) / seconds) }
            play("opacity", on: [square], from: now, to: now + seconds) { _ in 1 }
        }
        defer { square.removeAllAnimations() }
        try await Task.sleep(for: time)
    }

    // MARK: Movement

    /// One way to a target, counted from there. `bend` is what pulls it off the straight line.
    private struct Way {
        let start, bend: CGPoint, from, to: TimeInterval
    }

    /// As a hand moves: with the least jerk, which this meets to within one percent.
    private static let gliding = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.5, y: 0), endControlPoint: UnitPoint(x: 0.5, y: 1))
    private static let opening = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.23, y: 1), endControlPoint: UnitPoint(x: 0.32, y: 1))

    /// From 90 ms for a hop to 220 ms across the screen.
    static func time(for distance: CGFloat) -> TimeInterval { min(0.22, 0.09 + distance / 10_000) }

    /// Sets out at once, and says when it will be there.
    private func fly(to target: CGPoint, isHome: Bool = false) -> TimeInterval {
        let now = clock(), leaves = !notch.isCornerOut
        cover(target)
        if leaves {
            cursor.position = notch.corner.origin
            notch.isCornerOut = true
            show(.works)
        }
        guard !reducesMotion() else {
            // Nothing travels. It goes out where it is, and comes up at its target.
            play("opacity", on: [cursor], from: now, to: now + 0.1) { isHome ? 1 - ($0 - now) * 10 : ($0 - now) * 10 }
            if !isHome { (cursor.position, cursor.path, face.path) = (target, Self.piece(1), Self.piece(1)) }
            return now
        }

        let way = CGPoint(x: cursor.position.x - target.x, y: cursor.position.y - target.y), distance = hypot(way.x, way.y)
        let before = form(now), behind = tail(now)
        if distance > 0 {
            // Out of the notch it first drops, and home it comes up from below, so that it never crosses the words. Between two
            // places it goes in a slight arc.
            let bend = leaves ? CGPoint(x: way.x, y: max(way.y * 0.2, way.y + 44))
                : isHome ? CGPoint(x: 0, y: max(way.y * 0.8, 44)) : CGPoint(x: way.x / 2, y: way.y / 2 - abs(way.x) * 0.08)
            ways = ways.filter { $0.to > behind } + [Way(start: way, bend: bend, from: now, to: now + Self.time(for: distance))]
        }
        cursor.position = target
        let arrival = ways.map(\.to).max() ?? now
        guard arrival > now else { return now }
        form = { min(1, before + ($0 - now) / 0.09, isHome ? max(0, (arrival - $0) / 0.09) : 1) }
        (cursor.path, face.path) = (Self.piece(isHome ? 0 : 1), Self.piece(isHome ? 0 : 1))
        play("position", on: [cursor], from: now, to: arrival, place)
        play("path", on: [cursor, face], from: now, to: arrival) { Self.piece(form($0)) }
        // The end of the line sets out 90 ms after the arrow, and is there 160 ms after it.
        if leaves || isHome || distance > 240 || behind < now {
            tail = { $0 < arrival + 0.16 ? behind + (arrival - behind) * min(max(($0 - now - 0.09) / (arrival - now + 0.07), 0), 1) : $0 }
            play("path", on: line, from: now, to: arrival + 0.16) { trail(from: tail($0), to: min($0, arrival)) }
        }
        return arrival
    }

    /// Where it is. Ways that it is still on add up, so a new target bends them and never makes it jump.
    private func place(at time: TimeInterval) -> CGPoint {
        ways.reduce(into: cursor.position) { place, way in
            let part = Self.gliding.value(at: (time - way.from) / (way.to - way.from)), rest = 1 - part
            place.x += rest * rest * way.start.x + 2 * part * rest * way.bend.x
            place.y += rest * rest * way.start.y + 2 * part * rest * way.bend.y
        }
    }

    private func trail(from start: TimeInterval, to end: TimeInterval) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: (0...48).map { place(at: start + (end - start) * Double($0) / 48) })
        return path
    }

    /// Everything is drawn from the time alone, in twice as many pictures as the screen can show.
    private func play(_ key: String, on layers: [CALayer], from start: TimeInterval, to end: TimeInterval, _ picture: (TimeInterval) -> Any) {
        let film = CAKeyframeAnimation(keyPath: key), last = ((end - start) * 240).rounded(.up)
        film.values = (0...Int(last)).map { picture(start + (end - start) * Double($0) / last) }
        (film.beginTime, film.duration) = (start, end - start)
        // Otherwise a picture made for the moment before the start shows the end.
        film.fillMode = .backwards
        film.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        for layer in layers { layer.add(film, forKey: key) }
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

    /// From 0, the corner of the notch, to 1, the arrow. What is round on the corner is pulled in and becomes the bite of the arrow.
    private static func piece(_ part: Double) -> CGPath {
        let corner = [(0, 0), (20, 0), (20, 10), (20, 20), (10, 20), (0, 20)].map { CGPoint(x: $0, y: $1) }
        // The quarters put both sides of the line on whole pixels.
        let arrow = [(0, 0), (18.25, 6.25), (18.25, 10.25), (10.25, 10.25), (10.25, 18.25), (6.25, 18.25)].map { CGPoint(x: $0, y: $1) }
        func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part) }
        let p = zip(corner, arrow).map(mix), path = CGMutablePath()
        path.addLines(between: [p[0], p[1], p[2], mix(p[2], p[3])])
        path.addQuadCurve(to: mix(p[4], p[3]), control: p[3])
        path.addLine(to: p[4])
        path.addLine(to: p[5])
        path.closeSubpath()
        return path
    }

    /// Two squares with the lime between them, 2 points wide.
    private static func box(_ side: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for side in [side + 3, side - 3] { path.addRect(CGRect(x: -side / 2, y: -side / 2, width: side, height: side)) }
        return path
    }

    // MARK: Panel

    /// Clear, and above everything but the notch, full-screen apps included.
    static func sheet() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(NSWindow.Level.screenSaver.rawValue - 1)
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
