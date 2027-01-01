import DiveCore
import Foundation
import Synchronization
import Testing
@testable import ClearDive

@Suite struct MeetingsTests {
    /// Answers with the next of its texts, and throws when there is none left.
    private final class Reader: DriverSource, Driver {
        let answers: Mutex<[String]>, asked = Mutex<[String]>([])
        init(_ answers: String...) { self.answers = Mutex(answers) }
        func warmUp() async {}
        func next() async throws -> any Driver { self }
        func end() {}
        func look(_ message: String, picture: Data?) -> AsyncThrowingStream<String, Error> {
            asked.withLock { $0.append(message) }
            let answer = answers.withLock { $0.isEmpty ? nil : $0.removeFirst() }
            return AsyncThrowingStream { stream in
                if let answer { stream.yield(answer) }
                stream.finish(throwing: answer == nil ? DriverError.failed("No network.") : nil)
            }
        }
    }

    private static let notes = """
        | 2026-12-30 17:00 | Planning | Sam Lee, Ada
        - task: Sam: send the venue the headcount, by January 2
        - decided: the poster is green
        | 2026-12-22 10:00 | Budget | Kim
        - said: 400 dollars are left for prizes
        """
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 11))!

    private func meetings(_ reader: Reader) -> Meetings { Meetings(finder: Finder(source: reader, longest: 40_000) { "" }) }

    @Test func knowsTheLastOnesBeforeSomebodyAsks() async {
        let reader = Reader(Self.notes), meetings = meetings(reader)
        #expect(await meetings.lines(about: "Draft a task list for my team since the last meeting", now: now).isEmpty)
        await meetings.refresh(now: now)
        #expect(reader.asked.withLock { $0 }[0].hasSuffix("Read the meetings with from_date 2026-12-01."))
        let lines = await meetings.lines(about: "Draft a task list for my team since the last meeting", now: now + 60)
        #expect(lines.count == 6 && lines[0].contains("read at 11:00") && lines[1...3] == ["Meeting 2026-12-30 17:00 | Planning | Sam Lee, Ada", "- task: Sam: send the venue the headcount, by January 2", "- decided: the poster is green"])
        // A question needs one word of it, and everything else two.
        #expect(await meetings.lines(about: "What colour is the poster?", now: now).dropFirst() == ["Meeting 2026-12-30 17:00 | Planning | Sam Lee, Ada: decided: the poster is green"])
        #expect(await meetings.lines(about: "Write Kim how much is left for the prizes", now: now).count == 2)
        #expect(await meetings.lines(about: "Open the poster", now: now).isEmpty)
        #expect(await meetings.lines(about: "Scroll down", now: now).isEmpty)
    }

    /// Notes may have to be read first, and a question about the calendar must not wait for that.
    @Test(arguments: [("Draft a task list for my team since the last meeting", true), ("What did we decide in the last meeting?", true), ("Summarize yesterday's sync", true), ("what was the meeting about", true),
                      ("What did Sam say in the design meeting?", true), ("What are my action items?", true), ("What's my next meeting?", false), ("Do I have a meeting today?", false), ("Join my meeting", false),
                      ("Put a meeting with Sam in my calendar", false), ("Call mom", false), ("What's on today?", false)])
    func knowsWhatIsAboutTheNotes(said: String, isAboutThem: Bool) { #expect(said.lowercased().contains(Meetings.talks) == isAboutThem) }

    /// There can have been another meeting since. Whoever looks further finds that out.
    @Test func oldNotesAreOnlyForWhoLooksFurther() async {
        let meetings = meetings(Reader(Self.notes))
        await meetings.refresh(now: now)
        #expect(await meetings.lines(about: "What are the tasks from the meeting?", now: now + 3600).isEmpty)
        #expect(await meetings.lines(about: "What are the tasks from the meeting?", isWide: true, now: now + 3600).count == 6)
        #expect(await meetings.lines(about: "How much is left for prizes?", now: now + 3600).count == 2)
    }

    @Test func takesWhatIsNewOrHasChanged() async {
        let reader = Reader(Self.notes, "| nothing", "| 2026-12-31 12:00 | Review | Ada\n- decided: we go on Monday\n| 2026-12-30 17:00 | Planning | Sam Lee, Ada, Kim\n- decided: the poster is blue"), meetings = meetings(reader)
        for minutes in [0.0, 3, 6, 12] { await meetings.refresh(now: now + minutes * 60) }
        let asked = reader.asked.withLock { $0 }
        #expect(asked.count == 3 && asked[1].contains("updated_after 2026-12-31T") && asked[1].contains("from_date 2026-12-01"))
        let lines = await meetings.lines(about: "What was decided in the meetings?", isWide: true, now: now + 720)
        #expect(lines.dropFirst() == ["Meeting 2026-12-31 12:00 | Review | Ada", "- decided: we go on Monday", "Meeting 2026-12-30 17:00 | Planning | Sam Lee, Ada, Kim", "- decided: the poster is blue",
                                      "Meeting 2026-12-22 10:00 | Budget | Kim", "- said: 400 dollars are left for prizes"])
    }

    /// Without the notes connected, or without a network, nobody has to hear of it, and it is not asked all the time.
    @Test func saysNothingWithoutNotes() async {
        let reader = Reader("I have no tools for meeting notes."), meetings = meetings(reader)
        for minutes in [0.0, 6, 60] { await meetings.refresh(now: now + minutes * 60) }
        #expect(reader.asked.withLock { $0.count } == 1)
        #expect(await meetings.lines(about: "What was decided in the meeting?", now: now + 3600).isEmpty)
    }
}
