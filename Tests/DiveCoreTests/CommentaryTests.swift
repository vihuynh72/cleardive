import Testing
@testable import DiveCore

/// What is said about a request, and when. The request is heard at 100.
@Suite struct CommentaryTests {
    private var commentary = Commentary("open the comments", at: 100, model: "Sonnet 5.6")

    @Test func namesTheModelWhenItIsSlow() {
        #expect(commentary.state(at: 104.9) == .thinking(since: 100) && commentary.change(after: 100.5) == 105)
        #expect(commentary.state(at: 105) == .thinking(since: 100, model: "Sonnet 5.6") && commentary.change(after: 105) == nil)
    }

    @Test mutating func theTitleStaysAndSingleStepsAreNotNamed() {
        commentary.take(.doing("Clicking that spot", careful: false), at: 101)
        #expect(commentary.state(at: 101) == .thinking(since: 100))
        commentary.take(.saying("Opening the comments"), at: 101.2)
        commentary.take(.doing("Pressing ⌘T", careful: false), at: 102)
        #expect(commentary.state(at: 110) == .working("Opening the comments", since: 100))
        commentary.take(.finished("The comments are open"), at: 102.2)
        guard case .did("The comments are open", "", let took?) = commentary.state(at: 200) else { Issue.record("not done"); return }
        #expect(abs(took - 2.2) < 0.001 && commentary.change(after: 103) == nil)
    }

    @Test mutating func theWishHasToDoWithoutATitle() {
        commentary.take(.heard("Open the comments of the top story"), at: 100.8)
        commentary.take(.doing("Clicking that spot", careful: false), at: 101)
        #expect(commentary.change(after: 101) == 102)
        #expect(commentary.state(at: 102) == .working("Open the comments of the top story", since: 100))
        commentary.take(.saying("Opening the comments"), at: 103)
        #expect(commentary.state(at: 103) == .working("Opening the comments", since: 100))
    }

    @Test mutating func namesWhatCannotBeUndone() {
        commentary.take(.saying("Writing to Sam Lee"), at: 101)
        commentary.take(.doing("Sending to Sam Lee", careful: true), at: 102)
        // It has gone, and that has not been seen yet.
        commentary.take(.looking(2), at: 103)
        #expect(commentary.state(at: 103) == .working("Sending to Sam Lee", since: 100))
        commentary.take(.doing("Clicking Back", careful: false), at: 104)
        #expect(commentary.state(at: 104) == .working("Writing to Sam Lee", since: 100))
    }

    @Test mutating func theClockStandsWhileThePersonHasTheMouse() {
        commentary.take(.saying("Signing up"), at: 101)
        commentary.take(.steppedBack, at: 104)
        #expect(commentary.state(at: 109) == .paused("Signing up", after: 4))
        commentary.take(.looking(3), at: 110)
        #expect(commentary.state(at: 110) == .working("Signing up", since: 106) && commentary.elapsed(at: 112) == 6)
    }

    @Test mutating func aQuestionStandsUntilItIsAnswered() {
        commentary.take(.asking("Which Sam?", ["Sam Lee", "Sam Ortiz"]), at: 102)
        #expect(commentary.state(at: 130) == .asking("Which Sam? Sam Lee Sam Ortiz"))
        commentary.hear("Lee.", at: 130)
        #expect(commentary.state(at: 130.2) == .thinking(since: 130))
        commentary.take(.saying("Writing to Sam Lee"), at: 131)
        #expect(commentary.state(at: 131) == .working("Writing to Sam Lee", since: 130))
    }

    @Test mutating func aNewWishGetsATitleOfItsOwn() {
        commentary.take(.saying("Opening the second story"), at: 101)
        commentary.hear("no, the third one", at: 103)
        #expect(commentary.state(at: 103) == .working("Opening the second story", since: 103))
        commentary.take(.saying("Opening the third story"), at: 104)
        #expect(commentary.state(at: 104) == .working("Opening the third story", since: 103))
        commentary.hear("and the fourth", at: 105)
        commentary.take(.doing("Clicking that spot", careful: false), at: 106)
        #expect(commentary.state(at: 107) == .working("and the fourth", since: 105))
    }
}

@Suite struct NotchStateTests {
    @Test(arguments: [
        (.did("Down"), 2.5), (.did(String(repeating: "a", count: 67)), 5.52), (.stopped(), 1.5),
        (.trouble(String(repeating: "a", count: 50)), 6), (.listening(), nil), (.working("One", since: 0), nil), (.asking("Which?"), nil),
    ] as [(NotchState, Double?)]) func staysAsLongAsItTakesToRead(state: NotchState, seconds: Double?) {
        #expect(state.stay.map { ($0 / .seconds(1) * 100).rounded() / 100 } == seconds)
    }
}
