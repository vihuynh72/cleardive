import AppKit
import DiveCore
import SwiftUI

@MainActor
final class NotchModel: ObservableObject {
    @Published var layout = NotchLayout(screenWidth: 0, left: nil, right: nil, inset: 0, menuBar: 0)
    @Published var state = NotchState.asleep
}

/// The app's face: a black shape that covers the notch and grows out of it.
/// It never takes the keyboard from the app in front.
@MainActor
final class NotchPanel {
    let model = NotchModel()
    private let panel = NonKeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
    private var screenWatch: NSObjectProtocol?

    init() {
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        // Above the menu bar, open menus and full-screen apps.
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = FirstClickHostingView(rootView: NotchView(model: model))
        screenWatch = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        place()
    }

    /// Sits on the screen with a notch, or at the top of the main screen when there is none.
    private func place() {
        let withNotch = NSScreen.screens.first { $0.auxiliaryTopLeftArea != nil }
        guard let screen = withNotch ?? NSScreen.main else { return }
        model.layout = NotchLayout(
            screenWidth: screen.frame.width,
            left: screen.auxiliaryTopLeftArea?.width, right: screen.auxiliaryTopRightArea?.width,
            inset: screen.safeAreaInsets.top, menuBar: screen.frame.maxY - screen.visibleFrame.maxY)
        panel.setFrame(model.layout.panelFrame(on: screen.frame), display: true)
        panel.orderFrontRegardless()
    }
}

private final class NonKeyPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Lets a click act at once in a window that is not key.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct NotchView: View {
    @ObservedObject var model: NotchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size = model.layout.size(for: model.state)
        let open = model.state != .asleep
        NotchShape(ear: open ? 8 : 0, corner: open ? 16 : 10)
            .fill(.black)
            .overlay(alignment: .bottom) {
                if open {
                    Text("Clear Dive · asleep")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.bottom, 11)
                        .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height)
            .onHover { model.state = $0 ? .peek : .asleep }
            .animation(reduceMotion ? nil : .spring(duration: 0.31, bounce: 0), value: model.state)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Clear Dive, asleep")
    }
}

/// The notch outline: square at the top edge of the screen, round at the bottom.
/// `ear` flares the top corners outward, the way the menu bar meets an open notch.
private struct NotchShape: Shape {
    var ear: CGFloat
    var corner: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, corner) }
        set { (ear, corner) = (newValue.first, newValue.second) }
    }

    func path(in r: CGRect) -> Path {
        let left = r.minX + ear, right = r.maxX - ear
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: left, y: r.minY + ear), control: CGPoint(x: left, y: r.minY))
        p.addLine(to: CGPoint(x: left, y: r.maxY - corner))
        p.addQuadCurve(to: CGPoint(x: left + corner, y: r.maxY), control: CGPoint(x: left, y: r.maxY))
        p.addLine(to: CGPoint(x: right - corner, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: right, y: r.maxY - corner), control: CGPoint(x: right, y: r.maxY))
        p.addLine(to: CGPoint(x: right, y: r.minY + ear))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: right, y: r.minY))
        p.closeSubpath()
        return p
    }
}
