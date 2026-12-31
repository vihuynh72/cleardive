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

    @Test mutating func aPartComesAfterThreeSecondsAndStaysAMoment() {
        commentary.take(.saying("Signing up"), at: 101)
        commentary.take(.saying("The name"), at: 101.5)
        #expect(commentary.state(at: 102.9) == .working("Signing up", since: 100) && commentary.change(after: 102) == 103)
        #expect(commentary.state(at: 103) == .working("Signing up", part: "The name", since: 100))
        commentary.take(.saying("The day"), at: 103.2)
        commentary.take(.saying("The guests"), at: 103.4)
        // Nobody could have read the one in the middle.
        #expect(commentary.state(at: 104.1) == .working("Signing up", part: "The name", since: 100))
        #expect(commentary.state(at: 104.2) == .working("Signing up", part: "The guests", since: 100))
        commentary.take(.saying("The last page"), at: 110)
        #expect(commentary.state(at: 110) == .working("Signing up", part: "The last page", since: 100))
    }

    @Test mutating func saysThatAHelperThinksWhileNothingElseHappens() {
        let quiet = NotchState.working("Building a house", since: 100), thinks = NotchState.working("Building a house", part: "Thinking it through", since: 100)
        commentary.take(.saying("Building a house"), at: 101)
        commentary.take(.doing("Thinking it through", careful: false), at: 105)
        // The hands go on meanwhile.
        commentary.take(.doing("Opening Blender", careful: false), at: 105.1)
        #expect(commentary.state(at: 107) == quiet)
        commentary.take(.doing("Thinking it through", careful: false), at: 108)
        #expect(commentary.state(at: 108.9) == quiet && commentary.change(after: 108) == 109)
        for time in [109.0, 130, 160] { #expect(commentary.state(at: time) == thinks) }
        commentary.take(.doing("Putting in import bpy", careful: false), at: 161)
        #expect(commentary.state(at: 161) == quiet)
    }

    @Test mutating func theWishStandsAboveALongThought() {
        commentary.take(.doing("Thinking it through", careful: false), at: 101)
        #expect(commentary.state(at: 130) == .working("open the comments", part: "Thinking it through", since: 100))
    }

    @Test mutating func showsWhatIsAboutToBeSent() {
        commentary.take(.saying("Writing to Sam Lee"), at: 101)
        commentary.take(.doing("Typing Running ten minutes late", careful: false), at: 101.5)
        commentary.take(.doing("Sending to Sam Lee", careful: true), at: 102)
        let sending = NotchState.working("Sending to Sam Lee", part: "“Running ten minutes late”", since: 100)
        #expect(commentary.state(at: 102) == sending)
        // It has gone, and that has not been seen yet.
        commentary.take(.looking(2), at: 103)
        #expect(commentary.state(at: 103) == sending)
        commentary.take(.doing("Clicking Back", careful: false), at: 104)
        #expect(commentary.state(at: 104) == .working("Writing to Sam Lee", since: 100))
    }

    @Test mutating func aNumberInAFormSaysLessThanThePart() {
        commentary.take(.saying("Signing up"), at: 101)
        commentary.take(.saying("Saturday, 3 guests"), at: 104)
        commentary.take(.doing("Typing 3", careful: false), at: 105)
        commentary.take(.doing("Sending the sign-up", careful: true), at: 106)
        #expect(commentary.state(at: 106) == .working("Sending the sign-up", part: "Saturday, 3 guests", since: 100))
    }

    @Test mutating func theClockStandsWhileThePersonHasTheMouse() {
        commentary.take(.saying("Signing up"), at: 101)
        commentary.take(.steppedBack(), at: 104)
        #expect(commentary.state(at: 109) == .paused("Signing up", after: 4))
        var asked = commentary
        asked.take(.steppedBack(isAsked: true), at: 104)
        #expect(asked.state(at: 109) == .paused("Signing up", after: 4, isAsked: true))
        // Whatever they say meanwhile waits too, until macOS has its answer.
        asked.hear("now the other one", at: 120)
        #expect(asked.state(at: 130) == .paused("Signing up", after: 0, isAsked: true))
        asked.take(.looking(4), at: 131)
        #expect(asked.state(at: 131) == .working("Signing up", since: 131))
        commentary.take(.looking(3), at: 110)
        #expect(commentary.state(at: 110) == .working("Signing up", since: 106) && commentary.elapsed(at: 112) == 6)
    }

    @Test mutating func anAnswerIsShownAndTheWorkGoesOn() {
        commentary.take(.asking("Which Sam?", ["Sam Lee", "Sam Ortiz"]), at: 102)
        #expect(commentary.state(at: 130) == .asking("Which Sam?", answers: ["Sam Lee", "Sam Ortiz"]))
        commentary.hear("Lee.", at: 130)
        #expect(commentary.state(at: 130.2) == .asking("Which Sam?", answers: ["Sam Lee", "Sam Ortiz"], picked: "Sam Lee"))
        #expect(commentary.change(after: 130) == 132 && commentary.state(at: 132) == .thinking(since: 130))
        // The first step comes a moment before the title.
        commentary.take(.doing("Clicking Message", careful: false), at: 130.8)
        #expect(commentary.state(at: 130.9) == .asking("Which Sam?", answers: ["Sam Lee", "Sam Ortiz"], picked: "Sam Lee"))
        commentary.take(.saying("Writing to Sam Lee"), at: 131)
        #expect(commentary.state(at: 131) == .working("Writing to Sam Lee", since: 130))
        commentary.take(.asking("Send it now?", ["Yes", "No"]), at: 140)
        commentary.hear("yes", at: 150)
        commentary.take(.doing("Clicking Send", careful: false), at: 150.5)
        #expect(commentary.state(at: 150.5) == .working("Writing to Sam Lee", since: 150))
    }

    @Test mutating func anAnswerThatFitsNoneOrSeveralPicksNone() {
        for words in ["Sam", "the second one"] {
            commentary.take(.asking("Which Sam?", ["Sam Lee", "Sam Ortiz"]), at: 102)
            commentary.hear(words, at: 103)
            #expect(commentary.state(at: 103) == .thinking(since: 103))
        }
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

    @Test mutating func saysThatWorkGoesOnByItself() {
        commentary.handsOver = true
        commentary.take(.finished("Working on cheerio"), at: 103)
        #expect(commentary.state(at: 103) == .began("Working on cheerio"))
    }

    @Test func aTipStandsBelowTheTitleUntilThereIsMoreToSay() {
        var commentary = Commentary("sign me up", at: 100, model: "", tip: "Say “stop” to end it")
        commentary.take(.saying("Signing up"), at: 101)
        #expect(commentary.state(at: 101) == .working("Signing up", part: "Say “stop” to end it", since: 100))
        commentary.take(.saying("The name"), at: 102)
        #expect(commentary.state(at: 103) == .working("Signing up", part: "The name", since: 100))
    }
}

@Suite struct NotchStateTests {
    @Test(arguments: [
        (.command("Down"), 0.9), (.did("Down"), 2.5), (.did(String(repeating: "a", count: 67)), 5.52), (.stopped(), 1.5),
        (.trouble(String(repeating: "a", count: 50)), 6), (.listening(), nil), (.working("One", since: 0), nil), (.asking("Which?"), nil),
    ] as [(NotchState, Double?)]) func staysAsLongAsItTakesToRead(state: NotchState, seconds: Double?) {
        #expect(state.stay.map { ($0 / .seconds(1) * 100).rounded() / 100 } == seconds)
    }
}
