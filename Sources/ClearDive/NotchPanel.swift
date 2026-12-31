import AppKit
import Combine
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
        let size = model.layout.size(for: model.state)
        let open = model.state != .asleep
        let shape = NotchShape(ear: open ? 8 : 0, corner: open ? 16 : 10)
        shape
            .fill(.black)
            .overlay(alignment: .bottom) {
                if open, model.state != .setup {
                    NotchLine(state: model.state)
                        .padding(.horizontal, 28)
                        .padding(.bottom, 11)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .top) {
                if model.state == .setup {
                    let card = model.layout.size(for: .setup)
                    SetupCard(report: setup.report, outcome: setup.outcome,
                              overrideList: Permissions.hasOverrideList,
                              request: setup.request, later: setup.close)
                        .padding(.top, model.layout.closed.height)
                        .frame(width: card.width, height: card.height)
                        .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .onHover { if model.state.isResting { model.state = $0 ? .peek : .asleep } }
            .onTapGesture { if model.state != .setup { click() } }
            // Only the shape moves. New words appear at once instead of fading in.
            .animation(reduceMotion ? nil : .spring(duration: 0.31, bounce: 0), value: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .accessibilityElement(children: model.state == .setup ? .contain : .ignore)
            .accessibilityLabel(model.state == .setup ? "Clear Dive setup" : "Clear Dive, \(NotchLine(state: model.state).text)")
            .accessibilityAddTraits(model.state == .setup ? [] : .isButton)
            .accessibilityAction { if model.state != .setup { click() } }
    }
}

/// One line under the notch: what it hears, what it did, or what went wrong.
private struct NotchLine: View {
    let state: NotchState

    var text: String {
        switch state {
        case .asleep, .setup: "asleep"
        case .peek: "Click to talk"
        case .loading(let part): part < 1 ? "Getting ready to listen, \(Int(part * 100))%" : "Starting"
        case .listening(let words): words.isEmpty ? "Listening" : words
        case .did(let what): what
        case .missed(let words): words
        case .reading(let say, _, _): "Read aloud: \(say)"
        case .trouble(let why): why
        }
    }

    var body: some View {
        if case .reading(let say, let heard, let progress) = state {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("“\(say)”").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Text(progress).font(.system(size: 11).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                }
                Text(heard.isEmpty ? "Read it aloud" : heard).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1).truncationMode(.head)
            }
            .foregroundStyle(.white)
            .transaction { $0.animation = nil }
        } else {
            line
        }
    }

    private var line: some View {
        HStack(spacing: 8) {
            Group {
                switch state {
                // It turns lime only once the microphone is open.
                case .loading: Circle().fill(.white.opacity(0.35)).frame(width: 7, height: 7)
                case .listening: Circle().fill(SetupCard.lime).frame(width: 7, height: 7)
                case .did: Image(systemName: "checkmark").foregroundStyle(SetupCard.lime)
                case .missed: Image(systemName: "questionmark")
                case .trouble: Image(systemName: "exclamationmark")
                case .asleep, .peek, .setup, .reading: EmptyView()
                }
            }
            .font(.system(size: 10, weight: .bold))
            .frame(width: state == .peek ? 0 : 12)
            // The newest words matter most, so a long sentence loses its beginning.
            Text(text)
                .lineLimit(isTrouble ? 2 : 1)
                .truncationMode(isTrouble ? .tail : .head)
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white.opacity(isMissed ? 0.6 : 0.9))
        .frame(maxWidth: .infinity, alignment: state == .peek ? .center : .leading)
        // The old words must not show through the new ones while the shape grows.
        .transaction { $0.animation = nil }
    }

    private var isTrouble: Bool { if case .trouble = state { true } else { false } }
    private var isMissed: Bool { if case .missed = state { true } else { false } }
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
