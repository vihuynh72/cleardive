import AppKit
import DiveCore
import Testing
@testable import ClearDive

@MainActor @Suite struct NotchPanelTests {
    /// macOS pushes windows below the menu bar when they sit lower than it, as the panel does while the setup card is open.
    @Test func staysAtTheTopOfTheScreen() throws {
        let screen = try #require(NSScreen.screens.first)
        let panel = NonKeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        let top = CGRect(x: screen.frame.midX - 240, y: screen.frame.maxY - 340, width: 480, height: 340)
        #expect(panel.constrainFrameRect(top, to: screen) == top)
    }

    private func model() -> NotchModel {
        let model = NotchModel()
        model.layout = NotchLayout(screenWidth: 1512, left: 663.5, right: 663.5, inset: 32, menuBar: 33)
        return model
    }

    /// Whether it becomes true within three seconds.
    private func soon(_ isTrue: () -> Bool) async -> Bool {
        for _ in 0..<600 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) }
        return isTrue()
    }

    @Test func thePanelHoldsEveryState() {
        let model = model(), words = Array(repeating: "word", count: 80).joined(separator: " ")
        let panel = model.layout.panelFrame(on: CGRect(x: 0, y: 0, width: 1512, height: 982))
        model.news = Array(repeating: words, count: 6)
        for state in [.asleep, .peek, .halfway, .setup, .typing(""), .typing(words), .loading(0.5), .listening,
                      .working(request: words, step: words), .steppedBack, .asking(words), .did(words), .stopped,
                      .missed(words), .trouble("\(words). \(words)"), .reading(say: words, heard: words, progress: "60 of 60")] as [NotchState] {
            model.state = state
            #expect(model.size.width + 16 <= panel.width && model.size.height + 20 <= panel.height, "\(state)")
        }
    }

    /// What the corner brings home is shown when it is there.
    @Test func aResultWaitsForTheCornerButNotForLong() async {
        let model = model()
        func shown() -> NotchState { model.moment(at: .now, reduceMotion: false).events.last!.state }
        model.state = .working(request: "", step: "")
        // It leaves from where it hangs.
        #expect(await soon { model.corner.minX == 129 && model.corner.minY > 25 })
        model.isCornerOut = true
        let work = NotchState.working(request: "Open it", step: "")
        model.state = work
        #expect(model.corner.origin == CGPoint(x: 129, y: 51))
        model.state = .did("One line, and then another one that is as long as the first")
        #expect(shown() == work && model.corner.minY > 51)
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
        let work = NotchState.working(request: "Open it", step: "")
        model.state = work
        model.isCornerOut = true
        try? await Task.sleep(for: .milliseconds(20))
        let watch = model.$state.sink { if case .stopped = $0 { model.isCornerOut = false } }
        model.state = .stopped
        let last = model.moment(at: .now, reduceMotion: false).events.suffix(2)
        #expect(last.map(\.state) == [work, .stopped] && last.map(\.isCornerOut) == [true, false])
        watch.cancel()
    }

    @Test func nothingIsDrawnAtRest() async {
        let model = model()
        model.state = .listening
        #expect(model.isMoving)
        #expect(await soon { !model.isMoving })
        model.level = { _ in 0.5 }
        #expect(await soon { model.isMoving })
        model.level = { _ in 0 }
        model.state = .asleep
        #expect(await soon { !model.isMoving })
    }

}
