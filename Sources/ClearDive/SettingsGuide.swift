import AppKit
import DiveCore
import SwiftUI

/// What the setup has to know about System Settings.
@MainActor enum SystemSettings {
    private static let name = "com.apple.systempreferences"
    static var isOpen: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: name).isEmpty }

    /// Its window with the sheets that hang from it, in AppKit's points. Nil while it is closed, minimised or behind another app.
    static var window: CGRect? {
        // What macOS asks comes from apps without a menu bar, so System Settings stays in front behind a question.
        guard let app = NSWorkspace.shared.menuBarOwningApplication, app.bundleIdentifier == name,
              let main = NSScreen.screens.first else { return nil }
        let all = windows(of: app.processIdentifier).reduce(CGRect.null) { $0.union($1) }
        return all.isNull ? nil : AgentCursor.area(of: all, top: main.frame.maxY)
    }
}

/// What the bar says about a permission.
struct GuideStep: Hashable {
    /// Where it is given: in the list, in a question from macOS, or nowhere any more.
    enum Kind { case list, question, done }
    let permission: Permission, kind: Kind
    var words = "", aside = ""

    /// Once it is given, what is true now.
    var line: String { kind == .done ? "It can \(permission.ability)" : words }
}

/// The bar beside System Settings. It says the one thing to do there, follows the window, and covers nothing of it.
@MainActor
final class SettingsBar: ObservableObject {
    /// What the bar is drawn from. New words are only written over the old ones when the view hears of them from here.
    @Published fileprivate var step: GuideStep?
    @Published fileprivate var side = BarPlace.Side.below
    @Published fileprivate var isHere = false
    private var following: Task<Void, Never>?
    /// The way that the bar comes up. The panel is that much longer, below the bar.
    fileprivate static let way: CGFloat = 8
    private lazy var panel: NSPanel = {
        let whole = CGRect(x: 0, y: 0, width: BarView.size.width, height: BarView.size.height + Self.way)
        let panel = NonKeyPanel(contentRect: whole, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // Above the window of System Settings, and below what macOS asks.
        (panel.backgroundColor, panel.isOpaque, panel.hasShadow, panel.level) = (.clear, false, false, .floating)
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        let handle = AppHandle(frame: whole), view = NSHostingView(rootView: BarStand(bar: self))
        (view.sizingOptions, view.frame) = ([], handle.bounds)
        handle.addSubview(view)
        panel.contentView = handle
        return panel
    }()

    nonisolated init() {}

    /// Without a step it goes away.
    func show(_ step: GuideStep?) {
        guard let step else {
            guard let following else { return }
            following.cancel()
            self.following = nil
            return hide()
        }
        if step != self.step {
            AccessibilityNotification.Announcement("\(step.line). \(step.aside)").post()
            self.step = step
        }
        if following == nil { following = Task { await follow() } }
    }

    private func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        isHere = false
    }

    private func follow() async {
        var last: CGRect?, still = 0
        while !Task.isCancelled {
            let window = SystemSettings.window
            (still, last) = (window == last ? still + 1 : 0, window)
            place(at: window)
            // As fast as the screen while the window is on the move, and gently otherwise.
            try? await Task.sleep(for: .milliseconds(still < 30 ? 16 : 100))
        }
    }

    private func place(at window: CGRect?) {
        guard let window else { return hide() }
        // The screen that shows most of it.
        let seen = NSScreen.screens.map { (screen: $0, part: $0.frame.intersection(window)) }
        guard let screen = seen.max(by: { $0.part.width * $0.part.height < $1.part.width * $1.part.height })?.screen else { return }
        let place = BarPlace(of: BarView.size, at: window, on: screen.visibleFrame), isNew = !panel.isVisible || place.side != side
        if isNew { (side, isHere) = (place.side, false) }
        let frame = place.frame
        panel.setFrame(CGRect(x: frame.minX, y: frame.minY - Self.way, width: frame.width, height: frame.height + Self.way), display: true)
        // It is there unseen first, and comes up with the next look, one frame later.
        if isNew { panel.orderFrontRegardless() } else if !isHere { withAnimation(.notch(0.2)) { isHere = true } }
    }
}

/// Holds the bar. Where the list is still the old one, dragging the bar carries the app, as from the Finder, because that list
/// takes it.
private final class AppHandle: NSView, NSDraggingSource {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point).map { _ in self } }

    override func mouseDragged(with event: NSEvent) {
        guard !Permissions.hasOverrideList else { return }
        let app = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL), place = convert(event.locationInWindow, from: nil)
        app.setDraggingFrame(CGRect(x: place.x - 20, y: place.y - 20, width: 40, height: 40),
                             contents: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
        beginDraggingSession(with: [app], event: event, source: self)
    }

    /// The app itself stays where it is, wherever it is dropped.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}

/// Lets the bar come up under the window, and keeps it at the edge that is near the window when its height changes.
private struct BarStand: View {
    @ObservedObject var bar: SettingsBar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let step = bar.step {
            BarView(step: step)
                .frame(width: BarView.size.width, height: BarView.size.height,
                       alignment: bar.side == .above || bar.side == .inside ? .bottom : .top)
                .opacity(bar.isHere ? 1 : 0)
                .offset(y: bar.isHere || reduceMotion ? 0 : SettingsBar.way)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

/// One step of the setup: what to press, what comes then or what it is for, and the corner of the notch, which gets a check.
struct BarView: View {
    /// With both lines. Without the quiet one it is lower.
    static let size = CGSize(width: 340, height: 57)
    let step: GuideStep
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isDone = step.kind == .done
        ZStack(alignment: .topLeading) {
            Ink.ground
            line(step.line, Ink.sans(16), Ink.ink, at: 25)
            if !step.aside.isEmpty { line(step.aside, Ink.sans(13), Ink.muted, at: 44) }
            Figure(text: step.permission.place).baseline(25).alignmentGuide(.leading) { $0.width - 310 }
        }
        .animation(.notch(0.2), value: step)
        .overlay(alignment: .bottomTrailing) {
            Ink.lime.frame(width: 20, height: 20).overlay {
                Block.check.trim(from: 0, to: isDone ? 1 : 0).stroke(Ink.onLime, lineWidth: 2)
                    .animation(isDone && !reduceMotion ? .linear(duration: 0.14).delay(0.04) : nil, value: isDone)
            }
        }
        .frame(width: Self.size.width, height: step.aside.isEmpty ? 39 : Self.size.height, alignment: .topLeading)
        // Cut out as one picture, or the black would show around the lime.
        .compositingGroup()
        .clipShape(Block(isPiece: false))
        .animation(reduceMotion ? nil : .notch(0.2), value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Clear Dive, \(step.permission.place). \(step.line). \(step.aside)")
    }

    /// New words are written over the old ones from left to right.
    private func line(_ text: String, _ font: NSFont, _ ink: Color, at baseline: CGFloat) -> some View {
        Text(text).font(Font(font)).foregroundStyle(ink).fixedSize().padding(.leading, NotchFace.margin).baseline(baseline)
            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .modifier(active: Written(part: 0), identity: Written(part: 1)),
                                                              removal: .opacity))
            .id(text)
    }
}

private struct Written: ViewModifier {
    let part: CGFloat

    func body(content: Content) -> some View {
        content.mask(alignment: .leading) { Rectangle().scaleEffect(x: part, anchor: .leading) }
    }
}

/// "1 of 3". A space in the mono is as wide as a digit, so the parts stand closer.
struct Figure: View {
    let text: String

    var body: some View {
        let parts = text.split(separator: " ")
        HStack(alignment: .firstTextBaseline, spacing: 3.5) {
            ForEach(parts.indices, id: \.self) { Text(parts[$0]) }
        }
        .font(Font(Ink.mono(12)))
        .foregroundStyle(Ink.muted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// The corners of the notch: on all four sides, or on the lower right one alone, as on its own corner and on what can be pressed.
struct Block: Shape {
    var isPiece = true
    /// Stands on the corner when something is done.
    static let check = Path { $0.addLines([CGPoint(x: 5, y: 10), CGPoint(x: 8.3, y: 13.2), CGPoint(x: 14.6, y: 6.4)]) }

    func path(in r: CGRect) -> Path {
        let round: CGFloat = 10, other = isPiece ? 0 : round
        return Path { p in
            p.move(to: CGPoint(x: r.minX + other, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - other, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + other), control: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - round))
            p.addQuadCurve(to: CGPoint(x: r.maxX - round, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + other, y: r.maxY))
            p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - other), control: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + other))
            p.addQuadCurve(to: CGPoint(x: r.minX + other, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
            p.closeSubpath()
        }
    }
}

extension View {
    /// Puts a text onto a line that many points below the upper edge.
    func baseline(_ y: CGFloat) -> some View { alignmentGuide(.top) { $0[.firstTextBaseline] - y } }
}

extension Animation {
    /// The curve of everything on the notch.
    static func notch(_ seconds: Double) -> Animation { .timingCurve(0.23, 1, 0.32, 1, duration: seconds) }
}
