import AppKit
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
}
