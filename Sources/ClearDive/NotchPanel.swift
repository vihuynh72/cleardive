import AppKit
import Combine
import DiveCore
import SwiftUI

@MainActor
final class NotchModel: ObservableObject {
    @Published var layout = NotchLayout(screenWidth: 0, left: nil, right: nil, inset: 0, menuBar: 0) { didSet { note() } }
    @Published var state = NotchState.asleep { didSet { if state != oldValue { note() } } }
    /// The work that goes on by itself, and what has ended while nobody looked.
    @Published var jobs: [NotchCopy.Job] = [] { didSet { note() } }
    /// The AI's cursor is the lower right corner of the notch, gone to work. While it is out, the notch has a hole there.
    @Published var isCornerOut = false { didSet { note() } }
    @Published private(set) var isPointerOn = false { didSet { note() } }
    /// While the AI clicks on something that lies below the notch. A click on the notch itself would end its work.
    @Published var letsClicksThrough = false
    /// How many lines have been typed.
    var typed = 0 { didSet { note() } }
    /// The middle of the upper edge of its screen, counted from the top left as in events.
    var top = CGPoint.zero
    /// How loud the voice was at a time that has passed, from 0 to 1.
    var level: (Double) -> Double = { _ in 0 }
    /// Somebody has pressed one of the answers.
    var onAnswer: (String) -> Void = { _ in }
    /// Says something to a person who cannot see the notch.
    var announce: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }

    /// What the notch says from now on. While the corner is on its way home with it, the notch still shows what was before.
    private(set) var copy = NotchCopy(.asleep, room: 0) { _, _ in 0 }
    private lazy var events = [NotchMoment.Event(at: 0, state: .asleep, copy: copy, isCornerOut: false)]
    /// Whether something moves. Only then it is drawn with every frame of the screen.
    @Published private(set) var isMoving = false
    /// When it was drawn once because something had come to rest or the clock went on.
    @Published private var still = 0.0
    private var watching: Task<Void, Error>?, arriving: Task<Void, Error>?, waiting: Task<Void, Error>?
    private var announced: String?

    func moment(at time: Date, reduceMotion: Bool) -> NotchMoment {
        // A picture can be meant for a time just before the state it shows.
        NotchMoment(now: max(time.timeIntervalSinceReferenceDate, events.last!.at, still), events: events, level: level, layout: layout,
                    jobs: jobs, reduceMotion: reduceMotion)
    }

    /// The place that reacts to the pointer: the black shape once nothing moves any more, and the whole notch while it sleeps.
    var size: CGSize { state == .asleep ? layout.closed : NotchFace.size(of: state, copy, in: layout) }

    /// Whether the notch lies above a place, counted from the top left as in events. The corner hangs out a little below it.
    func covers(_ place: CGPoint) -> Bool {
        CGRect(x: top.x - size.width / 2, y: top.y, width: size.width, height: size.height + 20).insetBy(dx: -4, dy: -4).contains(place)
    }

    /// Where the corner is, counted from the top left as in events. The cursor leaves from here, and comes home to where the
    /// corner belongs in the shape that the notch will have then.
    var corner: CGRect {
        let side = NotchFace.corner, m = moment(at: .now, reduceMotion: false), dip = isCornerOut ? 0 : NotchDrawing(m: m, middle: 0).dip(at: m.now)
        return CGRect(x: top.x + size.width / 2 - side, y: top.y + size.height - side + dip, width: side, height: side)
    }

    var spoken: String {
        let lines = copy.rows.map(\.text)
        guard lines.isEmpty else { return lines.joined(separator: ", ") }
        return state.isUnderway ? "thinking" : state.mayHear ? "listening" : "asleep"
    }

    /// Whoever only passes by on the way to the menu bar is not meant.
    func pointer(_ isOn: Bool, opens: @escaping () -> NotchState) {
        arriving?.cancel()
        guard isOn else {
            isPointerOn = false
            if state.isResting { state = .asleep }
            return
        }
        arriving = Task {
            try await Task.sleep(for: .milliseconds(120))
            isPointerOn = true
            if state.isResting { state = opens() }
        }
    }

    private func note() {
        copy = NotchCopy(state, jobs: jobs, typed: typed, isPointerOn: isPointerOn, room: NotchFace.room(in: layout.closed), width: NotchFace.width)
        speak()
        guard isCornerOut, state.comesWithTheCorner, events.last!.state != state else { return draw() }
        // In case it does not come.
        waiting = waiting ?? Task {
            try await Task.sleep(for: .milliseconds(300))
            draw()
        }
    }

    private func draw() {
        waiting?.cancel()
        waiting = nil
        let now = Date.timeIntervalSinceReferenceDate, last = events.last!
        if last.state != state || last.copy != copy || last.isCornerOut != isCornerOut {
            // Two changes can belong together, and then nobody has seen the first one.
            if now - last.at < 0.002, events.count > 1 { events.removeLast() }
            // A movement can start out of the one before it, so the last few are kept.
            events = events.suffix(11) + [NotchMoment.Event(at: now, state: state, copy: copy, isCornerOut: isCornerOut)]
        }
        isMoving = true
        watching?.cancel()
        watching = Task { try await watch(until: now + (state.isUnderway && !isCornerOut ? 1.6 : 0.3)) }
    }

    /// Nothing is drawn while nothing moves. So this looks out for the voice, and for the next second of the clock.
    private func watch(until rest: Double) async throws {
        var clock = ""
        while true {
            try await Task.sleep(for: .milliseconds(33))
            let now = Date.timeIntervalSinceReferenceDate
            let moves = now < rest || state.mayHear && stride(from: 0, through: 0.2, by: 0.01).contains { level(now - $0) > 0.1 }
            let time = if case .clock(let since) = copy.figure { NotchCopy.clock(now - since) } else { "" }
            if moves != isMoving || !moves && time != clock { still = now }
            if moves != isMoving { isMoving = moves }
            clock = time
            if case .clock = copy.figure { continue }
            guard moves || state.mayHear else { return }
        }
    }

    /// Each thing is said once: what it does, a question, a result, and what went wrong.
    private func speak() {
        if let news = state.news {
            if news != announced { announce(news) }
            announced = news
        } else if copy.rows.isEmpty {
            announced = nil
        }
    }
}

/// The app's face: a black shape that covers the notch and grows out of it.
/// It never takes the keyboard from the app in front.
@MainActor
final class NotchPanel {
    let model = NotchModel()
    let setup: SetupGuide
    /// What a click on the notch does, and one on "Type instead".
    var onClick = {}, onType = {}
    /// Everything else. The menu bar can be too full to show it, so the notch leads there too: its corner, and the second button.
    var menu: NSMenu?
    let field = TypingField()
    private let panel = NotchPanel.window()
    /// macOS lets clicks through the clear parts of a window, but never again once `ignoresMouseEvents` was set on it, to whatever
    /// value. So nobody sets it on the notch. While the AI clicks on something that lies below, this one takes its place: it looks the
    /// same, and everything goes through.
    private lazy var ghost = {
        let ghost = Self.window()
        ghost.ignoresMouseEvents = true
        ghost.contentView = NSHostingView(rootView: NotchView(model: model, setup: setup, click: {}, type: {}, send: {}, more: {}))
        return ghost
    }()
    private var swap: Task<Void, Error>?
    private var screenWatch: NSObjectProtocol?
    private var stateWatch: AnyCancellable?, typingWatch: AnyCancellable?, clickWatch: AnyCancellable?

    init() {
        setup = SetupGuide(notch: model)
        // Above the menu bar, open menus and full-screen apps. While the setup card is open it sits
        // lower, so that the questions macOS asks appear on top of it.
        stateWatch = model.$state.sink { [panel] state in panel.level = state == .setup ? .floating : .screenSaver }
        clickWatch = model.$letsClicksThrough.removeDuplicates().dropFirst().sink { [weak self] in self?.swap(for: $0) }
        // Before the view exists, or it would slide in from the corner at launch.
        place()
        let view = FirstClickHostingView(rootView: NotchView(model: model, setup: setup, click: { [weak self] in self?.onClick() },
                                                             type: { [weak self] in self?.onType() }, send: field.send,
                                                             more: { [weak self] in self?.openMenu() }))
        view.secondClick = { [weak self] in self?.openMenu() }
        panel.contentView = view
        field.onGrow = { [model] in model.typed = $0 }
        // One turn later, when the notch knows how many lines stand above the field.
        typingWatch = model.$state.map { if case .typing = $0 { true } else { false } }.removeDuplicates()
            .receive(on: DispatchQueue.main).sink { [weak self] isTyping in isTyping ? self?.openField() : self?.field.close() }
        screenWatch = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
    }

    /// Below the open notch, flush with its right edge.
    private func openMenu() {
        guard let menu else { return }
        // Whoever is quick clicks before it has opened under the pointer.
        if model.state == .asleep { model.state = setup.isUnderway ? .halfway : .peek }
        // Its width depends on what it says today.
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.popUp(positioning: nil, at: CGPoint(x: panel.frame.midX + model.size.width / 2 - menu.size.width,
                                                 y: panel.frame.maxY - model.size.height - 6), in: nil)
    }

    private static func window() -> NonKeyPanel {
        let panel = NonKeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        (panel.backgroundColor, panel.isOpaque, panel.hasShadow) = (.clear, false, false)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }

    private func swap(for clicksThrough: Bool) {
        let (new, old) = clicksThrough ? (ghost, panel) : (panel, ghost)
        new.level = old.level
        new.setFrame(old.frame, display: true)
        new.orderFrontRegardless()
        swap?.cancel()
        // The new one has to be on the screen first, or the notch would flash.
        swap = Task {
            try await Task.sleep(for: .milliseconds(20))
            old.orderOut(nil)
        }
    }

    private func openField() {
        guard let line = model.copy.field else { return }
        let left = panel.frame.midX - model.size.width / 2 + NotchFace.margin
        field.open(on: CGPoint(x: left, y: panel.frame.maxY - model.layout.closed.height - line), room: NotchFace.room(in: model.layout.closed))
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
    let click: () -> Void, type: () -> Void, send: () -> Void, more: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isSetup = model.state == .setup
        TimelineView(.animation(paused: !model.isMoving)) { time in
            NotchFace(moment: model.moment(at: time.date, reduceMotion: reduceMotion))
        }
        .accessibilityHidden(true)
        .overlay(alignment: .top) {
            if isSetup {
                SetupCard(report: setup.report, top: model.layout.closed.height, setUp: setup.goOn, later: setup.close)
                    .frame(width: model.size.width, height: model.size.height)
                    .transition(.opacity)
            } else {
                places
            }
        }
        .animation(.easeOut(duration: 0.15), value: isSetup)
    }

    /// Where the notch can be clicked: all of it, and in it the second thing to do, the answers, or the key that sends.
    private var places: some View {
        ZStack(alignment: .topLeading) {
            // Below the others, so that a click on one of them is not one on the notch too.
            Color.clear
                .contentShape(.rect)
                .onTapGesture(perform: click)
                .accessibilityElement()
                .accessibilityLabel("Clear Dive, \(model.spoken)")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, click)
            let closed = model.layout.closed.height, room = NotchFace.room(in: model.layout.closed)
            if !model.copy.side.isEmpty, let row = model.copy.rows.first {
                let wide = NotchFace.width(model.copy.side, .quiet)
                place(model.copy.side, CGRect(x: NotchFace.margin + room - wide, y: closed + row.y - 14, width: wide, height: 20), type)
            }
            ForEach(answers, id: \.text) { answer in
                place(answer.text, answer.frame.offsetBy(dx: NotchFace.margin, dy: closed)) { model.onAnswer(answer.text) }
            }
            let side = NotchFace.corner, corner = CGRect(x: model.size.width - side, y: model.size.height - side, width: side, height: side)
            if case .typing = model.state { place("Send", corner, send) }
            if [.peek, .halfway].contains(model.state) { place("Menu", corner, more) }
            // It hangs out below the notch, and whoever aims at the one lit thing there means it.
            if model.state.isUnderway, !model.isCornerOut { place("Stop", corner.offsetBy(dx: 0, dy: 16), click) }
        }
        .frame(width: model.size.width, height: model.size.height)
        .onHover { model.pointer($0) { setup.isUnderway ? .halfway : .peek } }
    }

    private var answers: [NotchCopy.Answer] {
        model.copy.rows.flatMap { row -> [NotchCopy.Answer] in if case .answers(let answers) = row.kind { answers } else { [] } }
    }

    /// It catches clicks a little around it.
    private func place(_ name: String, _ frame: CGRect, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Color.clear.contentShape(.rect) }
            .buttonStyle(.plain)
            .frame(width: frame.width + 12, height: frame.height + 12)
            .offset(x: frame.minX - 6, y: frame.minY - 6)
            .accessibilityLabel(name)
    }
}
