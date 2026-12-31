import DiveCore
import Foundation
import Testing
@testable import ClearDive

@MainActor struct ScribeTests {
    private let recorder = HandsTests.Recorder(), field: PretendField
    init() { field = PretendField(recorder) }

    private func scribe(_ corrections: [String: String] = [:]) -> Scribe {
        let hands = Hands(gate: recorder.gate, output: recorder.take, pointerPlace: { .zero }, isHeld: { false })
        return Scribe(runner: Runner(gate: recorder.gate, hands: hands, watch: nil), names: { SoundAlikes(["Cognee"]) { !["cogni", "kwin", "quynh"].contains($0) } }, place: field,
                      corrected: { corrections[$0] ?? $0 })
    }

    private func soon(_ isTrue: () -> Bool) async -> Bool {
        for _ in 0..<400 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) }
        return isTrue()
    }

    /// Only the piece that differs is replaced, however much stands behind it, and the caret is at the end again.
    @Test(arguments: [false, true]) func changesWhatWasNotAllYet(isStubborn: Bool) async {
        field.isStubborn = isStubborn
        let scribe = scribe()
        scribe.hear("Put it into cogni.")
        scribe.hear("I think that we should.", isDraft: true)
        #expect(await soon { field.text == "Put it into Cognee. I think that we should" })
        scribe.hear("I think, that we should go home.")
        #expect(await soon { field.text == "Put it into Cognee. I think, that we should go home." })
        #expect(field.deleted == (isStubborn ? 15 : 0))
        scribe.hear("Bye.")
        #expect(await soon { field.text == "Put it into Cognee. I think, that we should go home. Bye." })
    }

    /// Where the field says nothing, a long text does not go for one comma.
    @Test func changesOnlyTheEndWhereItCannotSee() async {
        field.isBlind = true
        let scribe = scribe()
        scribe.hear("I think that we should.", isDraft: true)
        scribe.hear("I think, that we would go home.")
        #expect(await soon { field.text == "I think that we would go home." } && field.deleted == 6)
    }

    @Test func closesTheListThatItsWordsHaveOpened() async {
        field.hasProposals = true
        let scribe = scribe()
        scribe.hear("I think that we should.", isDraft: true)
        scribe.hear("I think that we should go home.")
        scribe.hear("Bye.")
        #expect(await soon { field.text == "I think that we should go home. Bye." } && !scribe.waits)
    }

    /// What is typed at a short pause is not the last word: it grows, it is corrected, and it can turn out to be an order.
    @Test func typesADraftAtOnce() async {
        let scribe = scribe(["We meet at three, no, four.": "We meet at four.", "It rains. Sorry, snows.": "It snows."])
        scribe.hear("We meet at three.", isDraft: true)
        #expect(await soon { field.text == "We meet at three" })
        scribe.hear("We meet at three, no, four.", isDraft: true)
        #expect(await soon { field.text == "We meet at three, no, four" })
        scribe.hear("We meet at three, no, four.")
        #expect(await soon { field.text == "We meet at four." })
        scribe.hear("It rains.", isDraft: true)
        scribe.hear("It rains.")
        scribe.hear("Sorry, snows.", isDraft: true)
        #expect(await soon { field.text == "We meet at four. It rains. Sorry, snows" })
        scribe.hear("Sorry, snows.")
        #expect(await soon { field.text == "We meet at four. It snows." })
        scribe.hear("Scratch.", isDraft: true)
        #expect(await soon { field.text == "We meet at four. It snows. Scratch" })
        scribe.hear("Scratch that.")
        #expect(await soon { field.text == "We meet at four." })
        // "Clear Dive, scroll down" with a pause after the first word.
        scribe.hear("Clear.", isDraft: true)
        scribe.dropDraft()
        scribe.hear("Bye.")
        #expect(await soon { field.text == "We meet at four. Bye." })
    }

    /// Nothing of theirs is deleted.
    @Test func leavesAloneWhatThePersonHasChanged() async {
        let scribe = scribe()
        scribe.hear("One.")
        #expect(await soon { field.text == "One." })
        field.write(" Mine")
        scribe.hear("Scratch that.")
        scribe.hear("Two.")
        #expect(await soon { field.text == "One. Mine Two." })
        scribe.hear("Scratch that.")
        #expect(await soon { field.text == "One. Mine" })
    }

    @Test func endsWithTheWish() async {
        let scribe = scribe()
        var wish: String?
        scribe.onEnd = { wish = $0; scribe.stop() }
        scribe.hear("On my way. Send it.")
        scribe.hear("Never typed.")
        #expect(await soon { wish == "send it" } && field.text == "On my way.")
        try? await Task.sleep(for: .milliseconds(100))
        #expect(field.text == "On my way.")
    }

    /// Also when they do it after the end.
    @Test(arguments: [false, true]) func learnsANameThatThePersonPutsRight(isAfterTheEnd: Bool) async {
        let scribe = scribe()
        var names: [String] = []
        scribe.onName = { names.append($0) }
        scribe.hear("Ask Kwin about it.")
        #expect(await soon { field.text == "Ask Kwin about it." })
        if isAfterTheEnd { scribe.stop() }
        field.change("Kwin", to: "Quynh")
        if !isAfterTheEnd { scribe.hear("Bye.") }
        #expect(await soon { names == ["Quynh"] })
        if !isAfterTheEnd { #expect(await soon { field.text == "Ask Quynh about it. Bye." }) }
    }
}
