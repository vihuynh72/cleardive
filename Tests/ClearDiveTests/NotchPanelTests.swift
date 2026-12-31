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

    @Test func thePanelHoldsEveryState() {
        let model = NotchModel(), words = Array(repeating: "word", count: 80).joined(separator: " ")
        model.layout = NotchLayout(screenWidth: 1512, left: 663.5, right: 663.5, inset: 32, menuBar: 33)
        let panel = model.layout.panelFrame(on: CGRect(x: 0, y: 0, width: 1512, height: 982))
        for state in [.asleep, .peek, .halfway, .setup, .typing(""), .typing(words), .loading(0.5), .listening, .did(words), .stopped, .missed(words), .steppedBack,
                      .asking(words), .working(request: words, step: ""), .working(request: words, step: words), .did(words),
                      .trouble("\(words). \(words)"), .reading(say: words, heard: words, progress: "60/60")] as [NotchState] {
            model.state = state
            #expect(model.size.width + 16 <= panel.width && model.size.height <= panel.height, "\(state)")
        }
    }
}
