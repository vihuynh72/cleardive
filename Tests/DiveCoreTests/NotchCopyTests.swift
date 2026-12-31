import CoreGraphics
import Testing
@testable import DiveCore

@Suite struct NotchCopyTests {
    /// Every letter is one point wide, and a line has room for 20.
    func copy(_ state: NotchState, after earlier: [NotchState] = []) -> NotchCopy {
        NotchCopy(state, after: earlier, room: 20) { CGFloat($0.count) }
    }

    func text(_ copy: NotchCopy) -> [String] { copy.lines.map(\.text) }

    @Test func showsNoWordsWhileSomebodySpeaks() {
        #expect(copy(.listening) == copy(.asleep))
        #expect(copy(.listening).lines.isEmpty)
    }

    @Test func showsTheRequestThenTheStepUnderIt() {
        let thinking = copy(.working(request: "", step: ""))
        #expect(thinking.lines.isEmpty && !thinking.hasCursor)

        let first = copy(.working(request: "Find a café near campus", step: ""))
        #expect(text(first) == ["Find a café near", "campus"])
        #expect(first.hasCursor && first.lines.allSatisfy { $0.look == .plain })

        let next = copy(.working(request: "Find a café near campus", step: "Opening Chrome"))
        #expect(text(next) == ["Find a café near…", "Opening Chrome"])
        #expect(next.lines.map(\.look) == [.quiet, .plain])
    }

    @Test func answersUnderTheRequest() {
        let work = NotchState.working(request: "Text Sam", step: "Typing")
        #expect(text(copy(.did("Sent to Sam"), after: [.listening, work])) == ["Text Sam", "Sent to Sam"])
        #expect(text(copy(.did("Sent to Sam"), after: [work, .asking("Which Sam?"), .steppedBack])) == ["Text Sam", "Sent to Sam"])
        // A known command says what it did, and an older request has nothing to do with it.
        #expect(text(copy(.did("Scrolled down"), after: [work, .did("Sent"), .listening])) == ["Scrolled down"])
    }

    @Test func onlyAShortAnswerStandsOnTheAccentColour() {
        #expect(copy(.did("Scrolled down")).lines.map(\.look) == [.done])
        #expect(copy(.did("Scrolled down")).mark == nil)
        let long = copy(.did("It closes at ten tonight and opens at eight"))
        #expect(long.lines.allSatisfy { $0.look == .plain } && long.mark == .end)
    }

    @Test func cutsWhatDoesNotFitAfterAWholeWord() {
        #expect(text(copy(.missed("one two three four five six seven eight nine ten"))) == ["one two three four", "five six seven…"])
        #expect(text(copy(.working(request: "https://example.com/a/long/address", step: ""))) == ["https://example.com…"])
        for copy in [copy(.asking("a bb ccc dddd eeeee ffffff ggggggg hhhhhhhh iiiiiiiii jjjjjjjjjj kkkkkkkkkkk llllllllllll mmmmmmmmmmmmm"))] {
            #expect(copy.lines.count == 4 && copy.lines.allSatisfy { $0.width <= 21 })
        }
    }

    @Test func saysWhatIsWrongAndThenWhatToDo() {
        let trouble = copy(.trouble("No microphone. Connect one."))
        #expect(text(trouble) == ["No microphone.", "Connect one."])
        #expect(trouble.lines.map(\.look) == [.plain, .quiet])
        #expect(trouble.mark == .trouble)
    }
}
