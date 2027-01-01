import CoreGraphics
import Testing
@testable import DiveCore

@Suite struct NotchCopyTests {
    /// Every letter is one point wide, and a line has room for 20 unless it says otherwise.
    func copy(_ state: NotchState, jobs: [NotchCopy.Job] = [], hint: String? = nil, typed: Int = 0, isPointerOn: Bool = false, room: CGFloat = 20) -> NotchCopy {
        NotchCopy(state, jobs: jobs, hint: hint, typed: typed, isPointerOn: isPointerOn, room: room) { text, _ in CGFloat(text.count) }
    }

    func text(_ copy: NotchCopy) -> [String] { copy.rows.map(\.text) }

    @Test func opensOnlyForWords() {
        for state in [.asleep, .listening(), .command("Down"), .thinking(since: 0)] as [NotchState] {
            #expect(copy(state).height == 0 && copy(state).rows.isEmpty, "\(state)")
        }
        #expect(copy(.command("Down")).figure == .word("Down") && copy(.thinking(since: 7)).figure == .clock(since: 7))
    }

    @Test(arguments: [
        (.peek, 35), (.loading(0.4), 53), (.working("One", since: 0), 35), (.working("One", part: "Two", since: 0), 53),
        (.did("One two three four five"), 57), (.asking("Which?", answers: ["A", "B"]), 73), (.typing(), 35), (.setup, 90),
        (.trouble("It is locked. It wants a password. Type it."), 72),
    ] as [(NotchState, CGFloat)]) func growsByWholeLines(state: NotchState, height: CGFloat) {
        #expect(copy(state, room: 60).height == height || copy(state).height == height)
    }

    @Test func theFieldGrowsWithTheText() {
        #expect(copy(.typing()).rows.map(\.kind) == [.grey] && copy(.typing(), typed: 1).rows.isEmpty)
        #expect([0, 1, 2, 5].map { copy(.typing(), typed: $0).height } == [35, 35, 57, 123])
        let closed = copy(.typing(why: "The lid is closed, so type it"))
        #expect(closed.rows.map(\.kind) == [.quiet, .quiet, .grey] && closed.field.map { $0 > 21 } == true)
        let asked = copy(.typing("Which Sam?", answers: ["Lee", "Ortiz"]), typed: 1, room: 100)
        #expect(copy(.typing()).field == 21 && asked.field == 83 && asked.height == 97)
    }

    @Test func leavesNoWordAloneOnTheLastLine() {
        #expect(text(copy(.did("one two three four five"))) == ["one two three", "four five"])
        #expect(text(copy(.did("one two three four"))) == ["one two three four"])
    }

    @Test func cutsWhatDoesNotFitAfterAWholeWord() {
        #expect(text(copy(.working("one two three four five six seven eight nine ten", since: 0))) == ["one two three four", "five six seven…"])
        #expect(text(copy(.working("https://example.com/a/long/address", since: 0))) == ["https://example.com…"])
        #expect(copy(.did(String(repeating: "word ", count: 80))).rows.count == 5)
        #expect(copy(.trouble("No. \(String(repeating: "word ", count: 80))")).rows.count == 4)
    }

    @Test func saysWhatIsWrongAndThenWhatToDo() {
        let trouble = copy(.trouble("No microphone. Connect one.", after: 2.36))
        #expect(text(trouble) == ["No microphone", "Connect one"] && trouble.rows.map(\.kind) == [.main, .quiet])
        #expect(trouble.figure == .number("2.4 s"))
    }

    @Test func aSentenceAloneHasNoFullStop() {
        #expect(text(copy(.did("It is open."))) == ["It is open"])
        #expect(text(copy(.did("Yes. It is."))) == ["Yes. It is."])
        #expect(text(copy(.did("It closes at 9 p.m."))) == ["It closes at 9 p.m."])
    }

    @Test func thePointerSaysWhatAClickDoes() {
        let work = NotchState.working("Opening it", part: "The first page", since: 0)
        #expect(text(copy(work)) == ["Opening it", "The first page"])
        #expect(text(copy(work, isPointerOn: true)) == ["Opening it", "Click to stop"])
        let jobs = [NotchCopy.Job(name: "site", now: "the contact form", done: 6, all: 14)]
        #expect(text(copy(.peek, jobs: jobs)) == ["Click to talk", "site"] && text(copy(.peek, hint: "Dictate")) == ["Dictate"])
    }

    /// Beside the camera there is room for two icons, and the clock stands on the other side.
    @Test func offersMoreOnlyWhenNothingGoesOn() {
        for state in [.did("It is open"), .stopped(after: 2), .trouble("It is locked"), .missed("open the"), .listening()] as [NotchState] { #expect(state.offersMore, "\(state)") }
        for state in [.asleep, .peek, .setup, .typing(), .thinking(since: 0), .working("Opening it", since: 0), .asking("Which?")] as [NotchState] { #expect(!state.offersMore, "\(state)") }
    }

    @Test func putsTheAnswersInTwoRowsAtMost() {
        let rows = copy(.asking("Which?", answers: ["one", "two", "three", "four", "five", "six"], picked: "two"), room: 80).rows.dropFirst()
        let answers = rows.map { row -> [NotchCopy.Answer] in if case .answers(let answers) = row.kind { answers } else { [] } }
        #expect(answers.map { $0.map(\.text) } == [["one", "two"], ["three", "four"]])
        #expect(answers[0].map(\.frame) == [CGRect(x: 0, y: 33, width: 27, height: 28), CGRect(x: 35, y: 33, width: 27, height: 28)])
        #expect(answers.map { $0.map(\.isPicked) } == [[false, true], [false, false]] && answers[1][0].frame.minY == 69)
    }

    @Test(arguments: [(0.4, "", "0.4 s"), (2.17, "2 s", "2.2 s"), (9.97, "9 s", "9 s"), (12.9, "12 s", "12 s"), (64, "1:04", "1:04"), (7859, "2 h 10", "2 h 10")])
    func tellsTheTime(seconds: Double, running: String, over: String) {
        #expect(NotchCopy.clock(seconds) == running && NotchCopy.took(seconds) == over)
    }
}
