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
    var words = "Done", aside = ""
}

/// The bar beside System Settings. It says the one thing to do there, follows the window, and covers nothing of it.
@MainActor
final class SettingsBar {
    private var step: GuideStep?, side = BarPlace.Side.below
    private var following: Task<Void, Never>?
    private lazy var view = NSHostingView<BarView?>(rootView: nil)
    private lazy var panel: NSPanel = {
        let panel = NonKeyPanel(contentRect: CGRect(origin: .zero, size: BarView.size), styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
        // Above the window of System Settings, and below what macOS asks.
        (panel.backgroundColor, panel.isOpaque, panel.hasShadow, panel.level) = (.clear, false, false, .floating)
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        let handle = AppHandle(frame: CGRect(origin: .zero, size: BarView.size))
        (view.sizingOptions, view.frame) = ([], handle.bounds)
        handle.addSubview(view)
        panel.contentView = handle
        return panel
    }()

    nonisolated init() {}

    /// Without a step it goes away.
    func show(_ step: GuideStep?) {
        self.step = step
        guard step != nil else {
            guard let following else { return }
            following.cancel()
            self.following = nil
            return panel.orderOut(nil)
        }
        draw()
        if following == nil { following = Task { await follow() } }
    }

    private func draw() { view.rootView = step.map { BarView(step: $0, side: side) } }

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
        guard let window else { return panel.orderOut(nil) }
        // The screen that shows most of it.
        let seen = NSScreen.screens.map { (screen: $0, part: $0.frame.intersection(window)) }
        guard let screen = seen.max(by: { $0.part.width * $0.part.height < $1.part.width * $1.part.height })?.screen else { return }
        let place = BarPlace(of: BarView.size, at: window, on: screen.visibleFrame)
        let appears = !panel.isVisible || place.side != side
        // It fades in where it belongs, and never flies there.
        if appears { panel.alphaValue = 0 }
        panel.setFrame(place.frame, display: true)
        guard appears else { return }
        side = place.side
        draw()
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.2
            panel.animator().alphaValue = 1
        }
    }
}

/// Holds the bar. Dragging it anywhere carries the app, as from the Finder, so that a list can take it.
private final class AppHandle: NSView, NSDraggingSource {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point).map { _ in self } }

    override func mouseDragged(with event: NSEvent) {
        let app = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL), place = convert(event.locationInWindow, from: nil)
        app.setDraggingFrame(CGRect(x: place.x - 20, y: place.y - 20, width: 40, height: 40), contents: BarView.icon)
        beginDraggingSession(with: [app], event: event, source: self)
    }

    /// The app itself stays where it is, wherever it is dropped.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}

/// Which permission it is about, what to do, and an arrow to the window where it is done.
struct BarView: View {
    static let size = CGSize(width: 330, height: 72)
    static let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    let step: GuideStep, side: BarPlace.Side
    var overrideList = Permissions.hasOverrideList

    var body: some View {
        HStack(spacing: 10) {
            if side == .right { arrow }
            Image(nsImage: Self.icon).resizable().frame(width: 40, height: 40)
            // One step fades into the next where it stands.
            ZStack(alignment: .leading) { words.id(step).transition(.opacity) }
                .frame(maxWidth: .infinity, alignment: .leading)
            if side != .right { arrow }
        }
        .animation(.easeOut(duration: 0.15), value: step)
        .padding(.horizontal, 12)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Ink.ground, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Ink.hairline) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Clear Dive, \(place), \(title). \(step.words). \(step.aside)")
    }

    private var place: String { "\(Permission.allCases.firstIndex(of: step.permission)! + 1) of \(Permission.allCases.count)" }
    private var title: String { step.permission.title(overrideList: overrideList) }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(place).font(Font(Ink.mono(10.5)))
                Text(title).font(Font(Ink.sans(11, .regular)))
            }
            .foregroundStyle(Ink.muted)
            Text(step.words)
                .font(Font(Ink.sans(13)))
                .foregroundStyle(step.kind == .done ? Ink.onLime : Ink.ink)
                .padding(.horizontal, step.kind == .done ? 5 : 0)
                .background(step.kind == .done ? Ink.lime : .clear)
            if !step.aside.isEmpty { Text(step.aside).font(Font(Ink.sans(12))).foregroundStyle(Ink.muted) }
        }
    }

    private var arrow: some View {
        let way = switch side { case .below, .inside: "up"; case .above: "down"; case .left: "right"; case .right: "left" }
        return Image(systemName: "arrow.\(way)").font(.system(size: 15, weight: .bold)).foregroundStyle(Ink.lime)
            .opacity(step.kind == .list ? 1 : 0)
    }
}
