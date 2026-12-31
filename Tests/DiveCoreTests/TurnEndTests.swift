import Testing
@testable import DiveCore

@Suite struct TurnEndTests {
    private func isOver(_ text: String, silence: Double, sameWords: Double? = nil, sinceWord: Double? = nil, sure: Float = 0,
                        isCommand: Bool = false) -> Bool {
        TurnEnd.isOver(silence: silence, sameWords: sameWords ?? silence, sinceWord: sinceWord ?? sameWords ?? silence,
                       text: text, isCommand: isCommand) { sure }
    }

    @Test func aCommandEndsAfterAShortSilence() {
        #expect(!isOver("Scroll down", silence: 0.28, isCommand: true))
        #expect(isOver("Scroll down", silence: 0.3, isCommand: true))
    }

    @Test func aCommandEndsInALoudRoomWhenNoWordFollows() {
        #expect(!isOver("Volume down", silence: 0, sameWords: 0.9, isCommand: true))
        #expect(isOver("Volume down", silence: 0, sameWords: 1, isCommand: true))
    }

    @Test func aWordThatDoesNotShowYetIsNotLost() {
        #expect(!isOver("", silence: 0.6, sameWords: 0, sure: 0.05))
        #expect(isOver("", silence: 0.6, sameWords: 0, sure: 0.8))
        #expect(isOver("", silence: 1.6, sameWords: 0))
    }

    @Test func theLongerTheSilenceTheLessSureItHasToBe() {
        let text = "Text Sam I'm running late"
        #expect(!isOver(text, silence: 0.1, sure: 0.99))
        #expect(isOver(text, silence: 0.3, sure: 0.86))
        #expect(!isOver(text, silence: 0.6, sure: 0.6))
        #expect(isOver(text, silence: 1, sure: 0.4))
        #expect(!isOver(text, silence: 1.5, sure: 0.05))
        #expect(isOver(text, silence: 1.6, sure: 0))
    }

    @Test(arguments: ["Open", "Text Sam and", "Search for the", "I want to", "Play, um,", "Tell her I'm"])
    func aSentenceThatNeedsMoreWaits(text: String) {
        #expect(!isOver(text, silence: 1.5, sure: 1))
        #expect(isOver(text, silence: 1.6, sure: 0))
    }

    @Test(arguments: ["Turn it on", "What is that", "Zoom in", "Theo"])
    func otherLastWordsDoNotWait(text: String) {
        #expect(isOver(text, silence: 0.5, sure: 0.7))
    }

    @Test func missingWordsAloneEndNothingSoon() {
        // While somebody says "um" there are no new words, and the sound says that it goes on.
        #expect(!isOver("Text Sam", silence: 0, sameWords: 3.4, sure: 0.05))
        #expect(isOver("Text Sam", silence: 0, sameWords: 3.5, sure: 0))
        // Somebody types, and every key sounds like the beginning of a word.
        #expect(isOver("Text Sam", silence: 0.2, sameWords: 0.2, sinceWord: 3.5, sure: 0))
        // The end in a loud room.
        #expect(!isOver("Text Sam", silence: 0, sameWords: 1.9, sure: 0.2))
        #expect(isOver("Text Sam", silence: 0, sameWords: 2, sure: 0.2))
    }

    @Test func theSoundIsAskedOnlyWhenItMatters() {
        var asked = 0
        let ask = { () -> Float in asked += 1; return 0 }
        _ = TurnEnd.isOver(silence: 0.1, sameWords: 0.5, sinceWord: 0.5, text: "Text Sam", isCommand: false, sure: ask)
        _ = TurnEnd.isOver(silence: 0.5, sameWords: 0.5, sinceWord: 0.5, text: "Scroll down", isCommand: true, sure: ask)
        _ = TurnEnd.isOver(silence: 0.5, sameWords: 0.5, sinceWord: 0.5, text: "Open", isCommand: false, sure: ask)
        #expect(asked == 0)
        _ = TurnEnd.isOver(silence: 0.2, sameWords: 0.5, sinceWord: 0.5, text: "Text Sam", isCommand: false, sure: ask)
        #expect(asked == 1)
    }
}
