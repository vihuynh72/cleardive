import AppKit
import Testing
@testable import ClearDive

@MainActor @Suite(.onAScreen) struct CurtainTests {
    /// It is never shown here.
    @Test func theCurtainKnowsTheKeys() throws {
        let curtain = Curtain()
        var returns = 0
        curtain.panel.onBack = { returns += 1 }
        for (code, isHeld) in [(36, false), (53, false), (36, true), (49, false)] as [(UInt16, Bool)] {
            curtain.panel.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: " ",
                                                                  charactersIgnoringModifiers: " ", isARepeat: isHeld, keyCode: code)))
        }
        #expect(returns == 2 && !curtain.isUp && curtain.panel.canBecomeKey && curtain.panel.level < .screenSaver)
    }
}
