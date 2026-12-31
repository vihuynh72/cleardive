import AppKit
import Combine
import DiveCore
import SwiftUI

@MainActor
final class NotchModel: ObservableObject {
    @Published var layout = NotchLayout(screenWidth: 0, left: nil, right: nil, inset: 0, menuBar: 0) {
        didSet { if layout != oldValue { note() } }
    }
    @Published var state = NotchState.asleep { didSet { note() } }
    /// How far the work has come that goes on by itself, and a line about each piece of it.
    @Published var progress: Double?
    var news: [String] = [] { didSet { if news != oldValue, state == .peek { note() } } }
    /// The AI's cursor is the lower right corner of the notch, gone to work. While it is out, the notch has a hole there.
    @Published var isCornerOut = false { didSet { if isCornerOut != oldValue { note() } } }
    /// The middle of the upper edge of its screen, counted from the top left as in events.
    var top = CGPoint.zero
    /// Where the corner belongs, counted the same way. The cursor leaves from here and comes home to it.
    var corner: CGRect {
        CGRect(x: top.x + size.width / 2 - NotchFace.corner, y: top.y + size.height - NotchFace.corner,
               width: NotchFace.corner, height: NotchFace.corner)
    }
    /// Whether something still moves because of the latest state.
    @Published private(set) var isMoving = false
    /// How loud the voice was at a time that has passed, from 0 to 1.
    var level: (Double) -> Double = { _ in 0 }
    private var events = [NotchMoment.Event(at: 0, state: .asleep, copy: NotchCopy(.asleep, room: 0) { _ in 0 }, isCornerOut: false)]
    private var settling: Task<Void, Error>?

    func moment(at time: Date, reduceMotion: Bool) -> NotchMoment {
        // A picture can be meant for a time just before the state it shows.
        NotchMoment(now: max(time.timeIntervalSinceReferenceDate, events.last!.at), events: events, level: level,
                    layout: layout, progress: progress, reduceMotion: reduceMotion)
    }

    /// The place that reacts to the pointer: the black shape once nothing moves any more, and the whole notch while it sleeps.
    var size: CGSize { state == .asleep ? layout.closed : NotchFace.size(of: state, lines: events.last!.copy.lines.count, in: layout) }

    var spoken: String {
        let lines = events.last!.copy.lines.map(\.text)
        guard lines.isEmpty else { return lines.joined(separator: ", ") }
        return state.isUnderway ? "thinking" : state.mayHear ? "listening" : "asleep"
    }

    private func note() {
        let copy = NotchCopy(state, after: events.map(\.state), news: news, room: NotchFace.room(in: layout.closed), width: NotchFace.width)
        // A movement can start out of the one before it, so the last few are kept.
        events = events.suffix(11) + [NotchMoment.Event(at: Date.now.timeIntervalSinceReferenceDate, state: state, copy: copy,
                                                          isCornerOut: isCornerOut)]
        isMoving = true
        settling?.cancel()
        settling = Task {
            try await Task.sleep(for: .seconds(0.3))
            isMoving = false
        }
    }
}

/// The app's face: a black shape that covers the notch and grows out of it.
/// It never takes the keyboard from the app in front.
@MainActor
final class NotchPanel {
    let model = NotchModel()
    let setup: SetupGuide
    /// What a click on the notch does, and one with the second button.
    var onClick = {}, onSecondClick = {}
    let field = TypingField()
    private let panel = NonKeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
    private var screenWatch: NSObjectProtocol?
    private var stateWatch: AnyCancellable?, typingWatch: AnyCancellable?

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
        let view = FirstClickHostingView(rootView: NotchView(model: model, setup: setup, click: { [weak self] in self?.onClick() }))
        view.secondClick = { [weak self] in self?.onSecondClick() }
        panel.contentView = view
        // One turn later, when the notch knows how many lines stand above the field.
        typingWatch = model.$state.map { if case .typing = $0 { true } else { false } }.removeDuplicates()
            .receive(on: DispatchQueue.main).sink { [weak self] isTyping in isTyping ? self?.openField() : self?.field.close() }
        screenWatch = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
    }

    private func openField() {
        let notch = panel.frame, black = model.size
        field.open(in: CGRect(x: notch.midX - black.width / 2 + NotchFace.margin, y: notch.maxY - black.height + TypingField.edge,
                              width: NotchFace.room(in: model.layout.closed), height: CGFloat(TypingField.rows) * 22))
    }

    /// Sits on the screen with a notch, or at the top of the main screen when there is none.
    private func place() {
        let withNotch = NSScreen.screens.first { $0.auxiliaryTopLeftArea != nil }
        guard let screen = withNotch ?? NSScreen.main else { return }
        model.layout = NotchLayout(
            screenWidth: screen.frame.width,
            left: screen.auxiliaryTopLeftArea?.width, right: screen.auxiliaryTopRightArea?.width,
            inset: screen.safeAreaInsets.top, menuBar: screen.frame.maxY - screen.visibleFrame.maxY)
        let main = NSScreen.screens.first?.frame ?? screen.frame
        model.top = CGPoint(x: screen.frame.midX, y: main.maxY - screen.frame.maxY)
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
    var secondClick = {}
    override func rightMouseDown(with event: NSEvent) { secondClick() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct NotchView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var setup: SetupGuide
    let click: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isSetup = model.state == .setup
        // Full speed while something moves, half for the voice, and nothing at all while the notch is asleep.
        TimelineView(.animation(minimumInterval: model.isMoving ? nil : 1 / 30,
                                paused: !model.isMoving && !model.state.mayHear)) { time in
            NotchFace(moment: model.moment(at: time.date, reduceMotion: reduceMotion))
        }
        .accessibilityHidden(true)
        .overlay(alignment: .top) {
            if isSetup {
                SetupCard(report: setup.report, setUp: setup.goOn, later: setup.close)
                    .padding(.top, model.layout.closed.height)
                    .frame(width: model.size.width, height: model.size.height)
                    .transition(.opacity)
            } else {
                Color.clear
                    .contentShape(.rect)
                    .frame(width: model.size.width, height: model.size.height)
                    .onHover { if model.state.isResting { model.state = !$0 ? .asleep : setup.isUnderway ? .halfway : .peek } }
                    .onTapGesture(perform: click)
                    .accessibilityElement()
                    .accessibilityLabel("Clear Dive, \(model.spoken)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, click)
            }
        }
        .animation(.easeOut(duration: 0.15), value: isSetup)
    }
}
