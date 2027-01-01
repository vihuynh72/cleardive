import AppKit
import DiveCore
import Testing
@testable import ClearDive

@MainActor @Suite(.onAScreen) struct NotchPanelTests {
    /// macOS pushes windows below the menu bar when they sit lower than it, as the panel does while the setup card is open.
    @Test func staysAtTheTopOfTheScreen() throws {
        let screen = try #require(NSScreen.screens.first)
        let panel = NonKeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        let top = CGRect(x: screen.frame.midX - 240, y: screen.frame.maxY - 340, width: 480, height: 340)
        #expect(panel.constrainFrameRect(top, to: screen) == top)
        // A pointer that is thrown up there comes to rest exactly on the edge.
        panel.setFrame(top, display: false)
        #expect(panel.holds(CGPoint(x: top.midX, y: top.maxY)) && !panel.holds(CGPoint(x: top.midX, y: top.maxY + 1)) && !panel.holds(CGPoint(x: top.maxX + 1, y: top.maxY)))
    }

    private func model() -> NotchModel {
        let model = NotchModel()
        model.announce = { _ in }
        model.layout = NotchLayout(screenWidth: 1512, left: 663.5, right: 663.5, inset: 32, menuBar: 33)
        return model
    }

    /// Whether it becomes true within three seconds.
    private func soon(_ isTrue: () -> Bool) async -> Bool {
        for _ in 0..<600 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) }
        return isTrue()
    }

    @Test func thePanelHoldsEveryState() {
        let model = model(), words = Array(repeating: "word", count: 80).joined(separator: " "), answers = Array(repeating: "an answer", count: 9)
        let panel = model.layout.panelFrame(on: CGRect(x: 0, y: 0, width: 1512, height: 982))
        model.typed = 5
        model.jobs = Array(repeating: .init(name: "a", now: words, done: 1, all: 2), count: 6)
        for state in [.asleep, .peek, .halfway, .setup, .typing(), .typing(words, answers: answers), .loading(0.5), .listening(),
                      .listening(words, such: words), .command("Down"), .thinking(since: 0, model: words), .working(words, part: words, since: 0),
                      .paused(words, after: 3), .asking(words, answers: answers), .did(words, proof: words, took: 9000), .began(words), .stopped(after: 3),
                      .missed(words), .trouble("\(words). \(words)"), .reading(say: words, heard: words, progress: "60 of 60")] as [NotchState] {
            model.state = state
            #expect(model.size.width + 16 <= panel.width && model.size.height + 20 <= panel.height, "\(state)")
        }
    }

    /// There are 42.5 points between the edge of the notch and the camera.
    @Test func everyCommandHasAWordThatFitsBesideTheCamera() {
        for name in ["Geist", "GeistMono"] {
            let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Fonts/\(name).ttf")
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
        let keys = ["return", "escape", "tab", "space", "delete", "up", "down", "left", "right", "pageup", "pagedown", "home", "end", "cmd+shift+s"]
        let commands = ReadAloud.commands.map(\.means) + keys.map { .press($0) } + [.forward, .bottom, .slower, .volume(100), .undo(times: 12), .minimize, .brighter, .showNumbers, .hideNumbers, .pick(250), .screenshot, .lock, .sleep, .wifi(true), .dark(true), .dark(false), .rest]
            + Command.Place.allCases.map { .window($0) }
        for command in commands where command != .stop {
            let width = NSAttributedString(string: command.word, attributes: [.font: Ink.sans(13)]).size().width
            #expect(width > 0 && width <= 42.5, "\(command)")
        }
    }

    /// The AI's clicks have to go through it there. It reaches further when it is open.
    @Test func knowsHowFarItReaches() {
        let model = model()
        var changes = 0
        model.onChange = { changes += 1 }
        model.top = CGPoint(x: 756, y: 0)
        let below = CGPoint(x: 756 - model.size.width / 2 - 20, y: 16)
        #expect(model.reach == CGRect(x: 663.5, y: 0, width: 185, height: 33) && model.reach.contains(CGPoint(x: 756, y: 10)) && !model.reach.contains(below))
        model.state = .working("Putting the window on the left half", since: 0)
        #expect(changes > 0 && model.reach.contains(below))
        // Its corner hangs out further down, but what is beside that has to go on taking clicks.
        #expect(model.reach.size == model.size)
    }

    @Test func opensOnlyForAPointerThatStays() async {
        let model = model()
        model.pointer(true) { .peek }
        model.pointer(false) { .peek }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(model.state == .asleep && !model.isPointerOn)
        model.pointer(true) { .peek }
        #expect(model.state == .asleep)
        #expect(await soon { model.state == .peek && model.isPointerOn })
        model.pointer(false) { .peek }
        #expect(model.state == .asleep)
    }

    /// What the corner brings home is shown when it is there.
    @Test func aResultWaitsForTheCornerButNotForLong() async {
        let model = model()
        func shown() -> NotchState { model.moment(at: .now, reduceMotion: false).events.last!.state }
        model.state = .thinking(since: 0)
        // It leaves from where it hangs.
        #expect(await soon { model.corner.minX == 129 && model.corner.minY > 25 })
        model.isCornerOut = true
        model.state = .working("Opening it", since: 0)
        #expect(model.corner.origin == CGPoint(x: 129, y: 48))
        model.state = .did("One line, and then another one that is as long as the first")
        #expect(shown() == .working("Opening it", since: 0) && model.corner.minY > 48)
        model.isCornerOut = false
        #expect(shown() == model.state)

        model.isCornerOut = true
        model.state = .trouble("It is locked")
        #expect(shown() != model.state)
        #expect(await soon { shown() == model.state })
    }

    /// Whoever watches the state can put the corner back while it changes. The two are one moment then.
    @Test func whatNobodyHasSeenDoesNotCount() async {
        let model = model()
        model.state = .working("Opening it", since: 0)
        model.isCornerOut = true
        try? await Task.sleep(for: .milliseconds(20))
        let watch = model.$state.sink { if case .stopped = $0 { model.isCornerOut = false } }
        model.state = .stopped(after: 2)
        let last = model.moment(at: .now, reduceMotion: false).events.suffix(2)
        #expect(last.map(\.state) == [.working("Opening it", since: 0), .stopped(after: 2)] && last.map(\.isCornerOut) == [true, false])
        watch.cancel()
    }

    @Test func nothingIsDrawnAtRest() async {
        let model = model()
        model.state = .listening()
        #expect(model.isMoving)
        #expect(await soon { !model.isMoving })
        model.level = { _ in 0.5 }
        #expect(await soon { model.isMoving })
        model.level = { _ in 0 }
        model.state = .asleep
        #expect(await soon { !model.isMoving })
    }

    @Test func saysEachThingOnce() {
        let model = model()
        var said: [String] = []
        model.announce = { said.append($0) }
        for _ in 0..<2 {
            for state in [.listening(), .thinking(since: 0), .working("Opening it", since: 0), .working("Opening it", part: "Page 2", since: 0), .paused("Opening it", after: 2),
                          .working("Opening it", since: 0), .asking("Which?", answers: ["A", "B"]), .did("It is open")] as [NotchState] { model.state = state }
        }
        #expect(said == ["Opening it", "Which?, A, B", "It is open", "Opening it", "Which?, A, B", "It is open"])
    }
}
