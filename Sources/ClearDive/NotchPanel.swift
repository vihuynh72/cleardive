import AppKit
import Combine
import DiveCore
import SwiftUI

@MainActor
final class NotchModel: ObservableObject {
    @Published var layout = NotchLayout(screenWidth: 0, left: nil, right: nil, inset: 0, menuBar: 0)
    @Published var state = NotchState.asleep
    static let font = Ink.sans(16)

    var copy: NotchCopy {
        NotchCopy(state, room: closed.width + 59) { NSAttributedString(string: $0, attributes: [.font: Self.font]).size().width }
    }

    var size: CGSize {
        let lines = copy.lines.count
        guard state != .asleep else { return closed }
        return CGSize(width: closed.width + 113, height: closed.height + (lines == 0 ? 0 : CGFloat(lines) * 22 + 16))
    }

    var spoken: String {
        let lines = copy.lines.map(\.text)
        return lines.isEmpty ? (state.isMicrophoneOpen ? "listening" : "asleep") : lines.joined(separator: ", ")
    }

    private var closed: CGSize { layout.closed }
}

/// The app's face: a black shape that covers the notch and grows out of it.
/// It never takes the keyboard from the app in front.
@MainActor
final class NotchPanel {
    let model = NotchModel()
    let setup: SetupGuide
    /// What a click on the notch does.
    var onClick = {}
    private let panel = NonKeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
    private var screenWatch: NSObjectProtocol?
    private var stateWatch: AnyCancellable?

    init() {
        setup = SetupGuide(notch: model)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        // Above the menu bar, open menus and full-screen apps. While the setup card is open it sits
        // lower, so that the questions macOS asks appear on top of it.
        stateWatch = model.$state.sink { [panel] state in panel.level = state == .setup ? .floating : .screenSaver }
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Before the view exists, or it would slide in from the corner at launch.
        place()
        panel.contentView = FirstClickHostingView(
            rootView: NotchView(model: model, setup: setup, click: { [weak self] in self?.onClick() }))
        screenWatch = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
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

final class NonKeyPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// macOS would push it below the menu bar whenever it sits lower than that, as it does while the setup card is open.
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

/// Lets a click act at once in a window that is not key.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct NotchView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var setup: SetupGuide
    let click: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isSetup = model.state == .setup, open = model.state != .asleep
        let copy = model.copy, size = isSetup ? CGSize(width: 460, height: model.layout.closed.height + 252) : model.size
        let shape = NotchShape(ear: open ? 8 : 0, corner: open ? 16 : 10)
        shape
            .fill(Ink.ground)
            .overlay(alignment: .topLeading) {
                NotchLines(copy: copy, isOpen: open && !isSetup, isListening: model.state.isMicrophoneOpen, closed: model.layout.closed)
            }
            .overlay(alignment: .top) {
                if isSetup {
                    SetupCard(report: setup.report, outcome: setup.outcome,
                              overrideList: Permissions.hasOverrideList,
                              request: setup.request, later: setup.close)
                        .padding(.top, model.layout.closed.height)
                        .frame(width: size.width, height: size.height)
                        .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .onHover { if model.state.isResting { model.state = $0 ? .peek : .asleep } }
            .onTapGesture { if !isSetup { click() } }
            // Only the shape moves. New words appear at once instead of fading in.
            .animation(reduceMotion ? nil : .spring(duration: 0.31, bounce: 0), value: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .accessibilityElement(children: isSetup ? .contain : .ignore)
            .accessibilityLabel(isSetup ? "Clear Dive setup" : "Clear Dive, \(model.spoken)")
            .accessibilityAddTraits(isSetup ? [] : .isButton)
            .accessibilityAction { if !isSetup { click() } }
    }
}

/// What the notch says, line by line. A dot beside the notch shows that the microphone is open.
private struct NotchLines: View {
    let copy: NotchCopy
    let isOpen: Bool
    let isListening: Bool
    let closed: CGSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Circle().fill(Ink.lime).frame(width: 7, height: 7).opacity(isListening ? 1 : 0).frame(height: closed.height)
            ForEach(copy.lines.indices, id: \.self) { row in
                let line = copy.lines[row]
                Text(line.text)
                    .font(Font(NotchModel.font))
                    .foregroundStyle(line.look == .quiet ? Ink.muted : line.look == .done ? Ink.lime : Ink.ink)
                    .frame(height: 22)
            }
        }
        .padding(.leading, 24)
        .opacity(isOpen ? 1 : 0)
        // The old words must not show through the new ones while the shape grows.
        .transaction { $0.animation = nil }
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
