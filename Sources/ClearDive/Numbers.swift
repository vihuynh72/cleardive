import AppKit
import DiveCore
import SwiftUI

/// Puts a number on everything that can be clicked in the window in front, for what has no name or a long one.
@MainActor
final class Numbers {
    private let panel: NSPanel, reader = ControlReader(), frame: (Int) async -> CGRect?
    private var tags = Tags([], in: .zero) { _ in 0 }, watch: Task<Void, Error>?
    /// The part of the screen that is seen of the window.
    private var area = CGRect.zero
    /// Whether that window is still the one in front at a place. Behind another one everything in it stays where it is.
    var isInFront: (CGPoint) -> Bool = { _ in true }
    /// The request whose things have the numbers. Nil when everything has one.
    private(set) var request: String?

    /// Tests pass a panel that never comes on screen, and where each control is.
    init(panel: NSPanel? = nil, frame: ((Int) async -> CGRect?)? = nil) {
        self.panel = panel ?? AgentCursor.sheet()
        self.frame = frame ?? { [reader] in await reader.frame(of: $0) }
    }

    var isShown: Bool { !tags.all.isEmpty }

    func tag(_ number: Int) -> Tags.Tag? { tags.all.indices.contains(number - 1) ? tags.all[number - 1] : nil }

    /// Looked up again, because the page may have moved.
    func place(of tag: Tags.Tag) async -> CGPoint? {
        guard let frame = await frame(tag.control)?.intersection(area), !frame.isEmpty else { return nil }
        let place = CGPoint(x: frame.midX, y: frame.midY)
        return isInFront(place) ? place : nil
    }

    /// On everything, or only on what a request like "click Reply" calls by name. Reading a window can take a second, and
    /// `isWanted` says whether anybody still wants it then.
    func show(for request: String? = nil, isWanted: () -> Bool) async throws {
        guard let app = NSWorkspace.shared.frontmostApplication, let front = windows().first(where: { $0.app == app.processIdentifier }), let main = NSScreen.screens.first,
              !Capture.staysOut(app.processIdentifier, app.bundleIdentifier ?? "") else { throw ActionError.refused("There is no window to number.") }
        // They have asked for it, so it may take longer than for a look.
        let window = front.frame, controls = await reader.read(app.processIdentifier, within: .seconds(1))?.controls ?? []
        guard isWanted() else { throw ActionError.stopped }
        // Counted from the top left, as events are.
        let screens = NSScreen.screens.map { ($0.frame, CGRect(x: $0.frame.minX, y: main.frame.maxY - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height)) }
        guard let (frame, screen) = screens.first(where: { $0.1.contains(CGPoint(x: window.midX, y: window.midY)) }) ?? screens.first else { return }
        panel.setFrame(frame, display: false)
        isInFront = { place in windows().first { $0.frame.contains(place) }?.number == front.number }
        await show(controls, chosen: request.map { ByName.called($0, in: controls) }, in: window.intersection(screen), on: screen)
        guard isShown else { throw ActionError.refused("This window does not say what can be clicked. Say what you want instead.") }
        self.request = request
    }

    func show(_ controls: [Control], chosen: Set<Int>? = nil, in area: CGRect, on screen: CGRect) async {
        (self.area, tags) = (area, Tags(controls, chosen: chosen, in: area, width: NumbersView.width))
        guard isShown else { return hide() }
        panel.contentView = NumbersView(tags: tags, area: screen)
        panel.orderFrontRegardless()
        // A few of them tell whether the page still stands where it did.
        let some = stride(from: 0, to: tags.all.count, by: max(tags.all.count / 5, 1)).map { tags.all[$0] }
        var frames: [CGRect?] = []
        for tag in some { frames.append(await frame(tag.control)) }
        watch?.cancel()
        watch = Task { [weak self] in
            for _ in 0..<100 {
                try await Task.sleep(for: .milliseconds(300))
                guard self?.isInFront(CGPoint(x: area.midX, y: area.midY)) == true else { break }
                for (tag, frame) in zip(some, frames) where await self?.frame(tag.control) != frame { return self?.hide() ?? () }
            }
            self?.hide()
        }
    }

    /// Only this one stays, in lime.
    func pointOut(_ number: Int) { (panel.contentView as? NumbersView)?.picked = number }

    func hide() {
        watch?.cancel()
        (tags, request) = (Tags([], in: .zero) { _ in 0 }, nil)
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

/// Small black tags with the corner missing, as the notch has it.
final class NumbersView: NSView {
    /// The only one that is still to be seen.
    var picked: Int? { didSet { needsDisplay = true } }
    private let tags: Tags, area: CGRect
    private static let look: [NSAttributedString.Key: Any] = [.font: Ink.mono(10.5, .semibold), .foregroundColor: NSColor(Ink.ink)]

    init(tags: Tags, area: CGRect) {
        (self.tags, self.area) = (tags, area)
        super.init(frame: CGRect(origin: .zero, size: area.size))
    }

    required init?(coder: NSCoder) { nil }

    static func width(_ number: Int) -> CGFloat { ("\(number)" as NSString).size(withAttributes: look).width.rounded(.up) + 8 }

    override var isFlipped: Bool { true }

    override func draw(_ dirty: NSRect) {
        for (i, tag) in tags.all.enumerated() where picked == nil || picked == i + 1 {
            let frame = tag.frame.offsetBy(dx: -area.minX, dy: -area.minY), cut: CGFloat = 4
            let shape = NSBezierPath()
            shape.move(to: CGPoint(x: frame.minX, y: frame.minY))
            for corner in [CGPoint(x: frame.maxX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.maxY - cut), CGPoint(x: frame.maxX - cut, y: frame.maxY - cut),
                           CGPoint(x: frame.maxX - cut, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY)] { shape.line(to: corner) }
            shape.close()
            // A thin light edge, so that it can be seen on black too.
            NSColor(Ink.ink).withAlphaComponent(0.55).setStroke()
            NSColor(picked == nil ? Ink.ground : Ink.lime).setFill()
            shape.fill()
            shape.lineWidth = 0.75
            shape.stroke()
            let text = "\(i + 1)" as NSString, size = text.size(withAttributes: Self.look)
            let look = Self.look.merging([.foregroundColor: NSColor(picked == nil ? Ink.ink : Ink.onLime)]) { $1 }
            text.draw(at: CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2), withAttributes: look)
        }
    }
}
