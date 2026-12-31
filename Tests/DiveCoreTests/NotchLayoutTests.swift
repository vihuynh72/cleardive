import CoreGraphics
import Testing
@testable import DiveCore

@Suite struct NotchLayoutTests {
    let macBook = NotchLayout(screenWidth: 1512, left: 663.5, right: 663.5, inset: 32, menuBar: 33)

    @Test func coversTheNotchExactly() {
        #expect(macBook.hasNotch)
        #expect(macBook.size(for: .asleep) == CGSize(width: 185, height: 33))
    }

    @Test func standsInWhereThereIsNoNotch() {
        let external = NotchLayout(screenWidth: 2560, left: nil, right: nil, inset: 0, menuBar: 24)
        #expect(!external.hasNotch)
        #expect(external.closed == CGSize(width: 185, height: 24))
    }

    @Test func keepsAHeightWhenTheMenuBarIsHidden() {
        let hidden = NotchLayout(screenWidth: 1920, left: nil, right: nil, inset: 0, menuBar: 0)
        #expect(hidden.closed.height == 24)
    }

    @Test func panelHangsFromTheTopCentreAndHoldsEveryState() {
        // A second screen can start anywhere, so the origin must not be assumed to be zero.
        let screen = CGRect(x: -1512, y: 200, width: 1512, height: 982)
        let panel = macBook.panelFrame(on: screen)
        #expect(panel.midX == screen.midX)
        #expect(panel.maxY == screen.maxY)
        for state in [.asleep, .peek, .setup, .loading(0.5), .listening(""), .did(""), .missed(""), .trouble(""),
                      .reading(say: "", heard: "", progress: "")] as [NotchState] {
            let size = macBook.size(for: state)
            #expect(size.width <= panel.width && size.height <= panel.height)
        }
    }
}
