import AppKit
import Combine
import DiveCore
import SwiftUI

@MainActor
final class NotchModel: ObservableObject {
    @Published var layout = NotchLayout(screenWidth: 0, left: nil, right: nil, inset: 0, menuBar: 0) { didSet { note() } }
    @Published var state = NotchState.asleep {
        didSet {
            // The drawer hangs on the open notch.
            if state == .asleep, holdsDrawer { state = .peek }
            if state != oldValue { note() }
        }
    }
    /// The work that goes on by itself, and what has ended while nobody looked.
    @Published var jobs: [NotchCopy.Job] = [] { didSet { note() } }
    /// The AI's cursor is the lower right corner of the notch, gone to work. While it is out, the notch has a hole there.
    @Published var isCornerOut = false { didSet { note() } }
    @Published private(set) var isPointerOn = false { didSet { if isPointerOn != oldValue { note() } } }
    /// While the AI clicks on something that lies below the notch. A click on the notch itself would end its work.
    @Published var letsClicksThrough = false
    /// What a click does where the pointer is, when it is not to talk.
    var hint: String? { didSet { if hint != oldValue { note() } } }
    /// How far the open drawer reaches down. It is measured as soon as there is something on it.
    var drawer: CGFloat = 0 { didSet { if drawer != oldValue { note() } } }
    var holdsDrawer = false {
        didSet {
            guard !holdsDrawer else { return }
            drawer = 0
            if state.isResting, !isPointerOn { state = .asleep }
        }
    }
    /// How many lines have been typed.
    var typed = 0 { didSet { note() } }
    /// The middle of the upper edge of its screen, counted from the top left as in events.
    var top = CGPoint.zero
    /// How loud the voice was at a time that has passed, from 0 to 1.
    var level: (Double) -> Double = { _ in 0 }
    /// Somebody has pressed one of the answers.
    var onAnswer: (String) -> Void = { _ in }
    /// Something has changed, perhaps the size too.
    var onChange = {}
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
    var size: CGSize { state == .asleep ? layout.closed : NotchFace.size(of: state, copy, drawer: drawer, in: layout) }

    /// Where it can be pressed, counted from the top left as in events. No more than that, or something below it would be dead.
    var reach: CGRect { CGRect(origin: CGPoint(x: top.x - size.width / 2, y: top.y), size: size) }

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
            if state.isResting, !holdsDrawer { state = .asleep }
            return
        }
        arriving = Task {
            try await Task.sleep(for: .milliseconds(120))
            isPointerOn = true
            if state.isResting { state = opens() }
        }
    }

    private func note() {
        copy = NotchCopy(state, jobs: jobs, hint: hint, typed: typed, isPointerOn: isPointerOn, room: NotchFace.room(in: layout.closed), width: NotchFace.width)
        onChange()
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
        if last.state != state || last.copy != copy || last.isCornerOut != isCornerOut || last.drawer != drawer {
            // Two changes can belong together, and then nobody has seen the first one.
            if now - last.at < 0.002, events.count > 1 { events.removeLast() }
            // A movement can start out of the one before it, so the last few are kept.
            events = events.suffix(11) + [NotchMoment.Event(at: now, state: state, copy: copy, isCornerOut: isCornerOut, drawer: drawer)]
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
    /// What a click on the notch does, and what its icons do.
    var onClick = {}, onDictate = {}, onType = {}
    /// What was typed on it, or nil when the person has left without it.
    var onTyped: (String?) -> Void = { _ in }
    /// Everything else.
    let drawer: Drawer
    let field = TypingField()
    /// One window shows the notch, and one feels it. The first is larger than the notch, so that the shape can grow without moving a
    /// window, and takes no click. The second is exactly as large as the notch. A single one would have to let clicks through where it
    /// is clear. macOS does that by itself, but now and then it takes the notch for clear too, and once `ignoresMouseEvents` was set
    /// on a window, to whatever value, it does it no more.
    private let picture = NotchPanel.window(), touch = NotchPanel.window()
    private var screenWatch: NSObjectProtocol?
    private var stateWatch: AnyCancellable?, typingWatch: AnyCancellable?, clickWatch: AnyCancellable?

    init(engines: Engines, jobs: Jobs) {
        setup = SetupGuide(notch: model)
        drawer = Drawer(notch: model, setup: setup, engines: engines, jobs: jobs)
        // Above the menu bar, open menus and full-screen apps. While the setup card is open it sits
        // lower, so that the questions macOS asks appear on top of it.
        stateWatch = model.$state.sink { [picture, touch] state in
            for window in [picture, touch] { window.level = state == .setup ? .floating : .screenSaver }
        }
        // For the moment in which the AI clicks on something that lies below.
        clickWatch = model.$letsClicksThrough.sink { [touch] in touch.ignoresMouseEvents = $0 }
        picture.ignoresMouseEvents = true
        // Before the view exists, or it would slide in from the corner at launch.
        place()
        picture.contentView = NSHostingView(rootView: NotchPicture(model: model))
        // Whoever wants to talk, dictate or type wants the notch, and not what hangs on it.
        func instead(_ act: @escaping (NotchPanel) -> Void) -> () -> Void {
            { [weak self] in
                self?.drawer.close()
                self.map(act)
            }
        }
        let view = TouchView(rootView: NotchTouch(model: model, setup: setup, drawer: drawer, click: instead { $0.onClick() },
                                                  dictate: instead { $0.onDictate() }, type: instead { $0.onType() }, send: field.send))
        view.sizingOptions = []
        view.secondClick = { [drawer] in drawer.toggle() }
        view.onPointer = { [weak self] in self?.pointer($0) }
        touch.contentView = view
        model.onChange = { [weak self] in self?.fit() }
        fit()
        field.onGrow = { [model] in model.typed = $0 }
        // One turn later, when the notch knows how many lines stand above the field.
        // Also when it goes from a request to a key, which needs the other field.
        typingWatch = model.$state.map { if case .typing(_, _, _, let use) = $0 { use } else { nil } }.removeDuplicates()
            .receive(on: DispatchQueue.main).sink { [weak self] use in use == nil ? self?.field.close() : self?.openField() }
        // The field closes with every answer, and there can be a next question.
        field.onEnd = { [weak self] text in
            self?.onTyped(text)
            if case .typing = self?.model.state { self?.openField() }
        }
        screenWatch = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
    }

    private static func window() -> NonKeyPanel {
        let panel = NonKeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        (panel.backgroundColor, panel.isOpaque, panel.hasShadow) = (.clear, false, false)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }

    private func pointer(_ isOn: Bool) { model.pointer(isOn) { [setup] in setup.isUnderway ? .halfway : .peek } }

    /// As large as the notch is about to be.
    private func fit() {
        let size = model.reach.size, frame = CGRect(x: picture.frame.midX - size.width / 2, y: picture.frame.maxY - size.height, width: size.width, height: size.height)
        guard frame != touch.frame else { return }
        touch.setFrame(frame, display: true)
        // It can have shrunk away from under the pointer, and nobody would say so.
        DispatchQueue.main.async { [weak self] in
            if let self, !touch.hasPointer { pointer(false) }
        }
    }

    private func openField() {
        guard let line = model.copy.field else { return }
        let left = picture.frame.midX - model.size.width / 2 + NotchFace.margin
        let use = if case .typing(_, _, _, let use) = model.state { use } else { NotchState.Typed.request }
        field.open(on: CGPoint(x: left, y: picture.frame.maxY - model.layout.closed.height - line), room: NotchFace.room(in: model.layout.closed), for: use)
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
        picture.setFrame(model.layout.panelFrame(on: screen.frame), display: true)
        for window in [picture, touch] { window.orderFrontRegardless() }
        fit()
    }
}

final class NonKeyPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// At the upper edge of the screen the pointer counts as above everything, for `contains`.
    var hasPointer: Bool { holds(NSEvent.mouseLocation) }
    func holds(_ point: CGPoint) -> Bool { NSMouseInRect(point, frame, false) }

    /// macOS would push it below the menu bar whenever it sits lower than that, as it does while the setup card is open.
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

/// Lets a click act at once in a window that is not key, and tells when the pointer comes and goes.
private final class TouchView<Content: View>: NSHostingView<Content> {
    var secondClick = {}
    var onPointer: (Bool) -> Void = { _ in }
    private var area: NSTrackingArea?

    override func rightMouseDown(with event: NSEvent) { secondClick() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area == nil else { return }
        area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area!)
    }

    override func mouseEntered(with event: NSEvent) {
        event.trackingArea === area ? onPointer(true) : super.mouseEntered(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        guard event.trackingArea === area else { return super.mouseExited(with: event) }
        // The window grows under the pointer, and that is no leaving.
        if (window as? NonKeyPanel)?.hasPointer != true { onPointer(false) }
    }
}

/// The black and the words.
struct NotchPicture: View {
    @ObservedObject var model: NotchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !model.isMoving)) { time in
            NotchFace(moment: model.moment(at: time.date, reduceMotion: reduceMotion))
        }
        .accessibilityHidden(true)
    }
}

/// What can be pressed on it.
struct NotchTouch: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var setup: SetupGuide
    @ObservedObject var drawer: Drawer
    let click: () -> Void, dictate: () -> Void, type: () -> Void, send: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isSetup = model.state == .setup
        ZStack(alignment: .top) {
            if isSetup {
                SetupCard(report: setup.report, top: model.layout.closed.height, setUp: setup.goOn, later: setup.close).transition(.opacity)
            } else {
                places
                // What leaves is gone at once, because the black below it goes too.
                if [.peek, .halfway].contains(model.state) || model.isPointerOn && model.state.offersMore {
                    icons.transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.12)), removal: .identity))
                }
                // Cut off where the black ends, which is on its way down for a moment.
                DrawerView(drawer: drawer, hasCorner: !model.state.isResting).frame(width: model.size.width, height: model.drawer, alignment: .top).clipped()
                    .animation(reduceMotion || model.drawer == 0 ? nil : .notch(0.2), value: model.drawer).offset(y: model.size.height - model.drawer)
            }
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.easeOut(duration: 0.15), value: isSetup)
    }

    /// The other things to do, at the right of "Click to talk". What each of them does stands in its place. While there is something
    /// else to read, two of them stand beside the camera.
    private var icons: some View {
        let isBeside = !model.state.isResting, closed = model.layout.closed.height
        // Without a line below, the lime corner is up there too.
        let isLow = isBeside && model.copy.rows.isEmpty
        return HStack(spacing: 0) {
            if model.state == .peek {
                let isOn = drawer.hearsItsName
                icon(isOn ? "ear.fill" : "ear", isOn ? "Hears “Clear Dive”" : "Call it by name", isOn: isOn) {
                    drawer.switchItsName()
                    model.hint = isOn ? "Only after a click" : "Now say “Clear Dive”"
                }
                icon("character.cursor.ibeam", "Dictate", act: dictate)
            }
            if model.state != .halfway { icon("keyboard", "Type instead", act: type) }
            if !isLow || drawer.isOpen { icon(drawer.isOpen ? "xmark" : "ellipsis", drawer.isOpen ? "Close" : "More", act: drawer.toggle) }
        }
        .padding(.trailing, isLow && !drawer.isOpen ? NotchFace.corner + 4 : isBeside ? 0 : 9)
        .frame(width: model.size.width, alignment: .trailing)
        .offset(y: isBeside ? (closed - 28) / 2 : closed + 1.5)
        .onDisappear { model.hint = nil }
    }

    private func icon(_ icon: String, _ name: String, isOn: Bool = false, act: @escaping () -> Void) -> some View {
        IconButton(icon: icon, name: name, isOn: isOn, onHover: { model.hint = $0 ? name : nil }, act: act)
    }

    /// Where the notch can be clicked: all of it, and in it the answers, or the key that sends.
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
            let closed = model.layout.closed.height
            ForEach(answers, id: \.text) { answer in
                place(answer.text, answer.frame.offsetBy(dx: NotchFace.margin, dy: closed)) { model.onAnswer(answer.text) }
            }
            let side = NotchFace.corner, corner = CGRect(x: model.size.width - side, y: model.size.height - side, width: side, height: side)
            if case .typing = model.state { place("Send", corner, send) }
        }
        .frame(width: model.size.width, height: model.size.height)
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
