import CoreGraphics
import Testing
@testable import DiveCore

@Suite struct NotchCopyTests {
    /// Every letter is one point wide, and a line has room for 20 unless it says otherwise.
    func copy(_ state: NotchState, news: [String] = [], room: CGFloat = 20) -> NotchCopy {
        NotchCopy(state, news: news, room: room) { text, _ in CGFloat(text.count) }
    }

    func text(_ copy: NotchCopy) -> [String] { copy.rows.map(\.text) }

    @Test func opensOnlyForWords() {
        for state in [.asleep, .listening, .loading(1), .working(request: "", step: "")] as [NotchState] {
            #expect(copy(state).height == 0 && copy(state).rows.isEmpty, "\(state)")
        }
    }

    @Test(arguments: [
        (.peek, 53), (.loading(0.4), 35), (.working(request: "One", step: ""), 35), (.working(request: "One", step: "Two"), 53),
        (.did("One two three four five"), 57), (.typing(""), 99), (.setup, 90),
        (.trouble("It is locked. It wants a password. Type it."), 72),
    ] as [(NotchState, CGFloat)]) func growsByWholeLines(state: NotchState, height: CGFloat) {
        #expect(copy(state, room: 60).height == height || copy(state).height == height)
    }

    @Test func leavesNoWordAloneOnTheLastLine() {
        #expect(text(copy(.did("one two three four five"))) == ["one two three", "four five"])
        #expect(text(copy(.did("one two three four"))) == ["one two three four"])
    }

    @Test func cutsWhatDoesNotFitAfterAWholeWord() {
        #expect(text(copy(.working(request: "one two three four five six seven eight nine ten", step: ""))) == ["one two three four", "five six seven…"])
        #expect(text(copy(.working(request: "https://example.com/a/long/address", step: ""))) == ["https://example.com…"])
        #expect(copy(.did(String(repeating: "word ", count: 80))).rows.count == 5)
        #expect(copy(.trouble("No. \(String(repeating: "word ", count: 80))")).rows.count == 4)
    }

    @Test func saysWhatIsWrongAndThenWhatToDo() {
        let trouble = copy(.trouble("No microphone. Connect one."))
        #expect(text(trouble) == ["No microphone", "Connect one"] && trouble.rows.map(\.kind) == [.main, .quiet])
    }

    @Test func aSentenceAloneHasNoFullStop() {
        #expect(text(copy(.did("It is open."))) == ["It is open"])
        #expect(text(copy(.did("Yes. It is."))) == ["Yes. It is."])
        #expect(text(copy(.did("It closes at 9 p.m."))) == ["It closes at 9 p.m."])
    }

    @Test(arguments: [(0.4, "", "0.4 s"), (2.17, "2 s", "2.2 s"), (9.97, "9 s", "9 s"), (12.9, "12 s", "12 s"), (64, "1:04", "1:04"), (7859, "2 h 10", "2 h 10")])
    func tellsTheTime(seconds: Double, running: String, over: String) {
        #expect(NotchCopy.clock(seconds) == running && NotchCopy.took(seconds) == over)
    }
}

@Suite struct NotchStateTests {
    @Test(arguments: [
        (.did("Down"), 2.5), (.did(String(repeating: "a", count: 67)), 5.52), (.stopped, 1.5),
        (.trouble(String(repeating: "a", count: 50)), 6), (.listening, nil), (.asking("Which?"), nil),
    ] as [(NotchState, Double?)]) func staysAsLongAsItTakesToRead(state: NotchState, seconds: Double?) {
        #expect(state.stay.map { ($0 / .seconds(1) * 100).rounded() / 100 } == seconds)
    }
}
