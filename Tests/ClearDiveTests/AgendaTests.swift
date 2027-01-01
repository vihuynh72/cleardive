import DiveCore
import Foundation
import Synchronization
import Testing
@testable import ClearDive

@Suite struct AgendaTests {
    /// Answers with what it was given, and throws without it.
    private final class Reader: DriverSource, Driver {
        let answer = Mutex<String?>(nil), asked = Mutex<[String]>([])
        init(_ answer: String?) { self.answer.withLock { $0 = answer } }
        func warmUp() async {}
        func next() async throws -> any Driver { self }
        func end() {}
        func look(_ message: String, picture: Data?) -> AsyncThrowingStream<String, Error> {
            asked.withLock { $0.append(message) }
            let answer = answer.withLock { $0 }
            return AsyncThrowingStream { stream in
                if let answer { stream.yield(answer) }
                stream.finish(throwing: answer == nil ? DriverError.failed("No network.") : nil)
            }
        }
    }

    private static let week = """
        | Thu Dec 31, 2:00 PM - 2:30 PM | Planning with Sam | https://meet.google.com/abc-defg-hij
        | Mon Jan 4, 9:00 AM - 10:15 AM | Physics 50 | Science Building 142
        """
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 11))!

    private func agenda(_ reader: Reader) -> Agenda { Agenda(finder: Finder(source: reader) { "" }) }

    @Test func isReadyBeforeSomebodyAsks() async {
        let reader = Reader(Self.week), agenda = agenda(reader)
        #expect(await agenda.lines(about: "What's my next meeting?", now: now).isEmpty)
        await agenda.refresh(now: now)
        #expect(reader.asked.withLock { $0 }[0].hasSuffix("List the events from now to the end of Wednesday, January 6."))
        let lines = await agenda.lines(about: "What's my next meeting?", now: now)
        #expect(lines.count == 3 && lines[0].hasSuffix("with everything until the end of Wednesday, January 6")
            && lines[1] == "Calendar: Thu Dec 31, 2:00 PM - 2:30 PM | Planning with Sam | https://meet.google.com/abc-defg-hij")
        #expect(await agenda.lines(about: "How does my day look?", now: now).count == 3)
        // Whoever wants to add something needs the way there too.
        #expect(await agenda.lines(about: "Put dinner with Sam in my calendar on Friday", now: now).last?.contains("open calendar.google.com/calendar/render?action=TEMPLATE") == true)
        // What it calls by name is enough.
        #expect(await agenda.lines(about: "Where is physics?", now: now).count == 1)
        #expect(await agenda.lines(about: "Scroll down and open the second story", now: now).isEmpty)
        #expect(await agenda.lines(about: "Search Google for red shoes", now: now).isEmpty)
    }

    /// Cut off, a link leads nowhere. Those of Teams have more than 200 letters.
    @Test func keepsTheWholeLink() async {
        let link = "https://teams.microsoft.com/l/meetup-join/" + String(repeating: "19%3ameeting_", count: 20) + "/0", reader = Reader("| Thu Dec 31, 2:00 PM - 2:30 PM | Planning with the whole crew of the hackathon | \(link)")
        let agenda = agenda(reader)
        await agenda.refresh(now: now)
        #expect(await agenda.lines(about: "Join my next meeting", now: now).last?.hasSuffix(link) == true)
    }

    @Test func looksAgainNowAndThen() async {
        let reader = Reader(Self.week), agenda = agenda(reader)
        for minutes in [0.0, 5, 19, 21, 25] { await agenda.refresh(now: now + minutes * 60) }
        #expect(reader.asked.withLock { $0.count } == 2)
        // After a night nobody may rely on it.
        #expect(await agenda.lines(about: "What's next?", now: now + 12 * 3600).isEmpty)
        // There is no network right after the lid was opened.
        reader.answer.withLock { $0 = nil }
        await agenda.refresh(now: now + 12 * 3600)
        reader.answer.withLock { $0 = "| nothing" }
        await agenda.refresh(now: now + 12 * 3600 + 121)
        #expect(await agenda.lines(about: "What's next?", now: now + 12 * 3600 + 130).first?.hasSuffix("until the end of Wednesday, January 6: nothing") == true)
    }

    @Test func leavesItWithoutACalendar() async {
        let reader = Reader("Google Calendar is not connected."), agenda = agenda(reader)
        for hour in 0..<6 { await agenda.refresh(now: now + Double(hour) * 3600) }
        #expect(reader.asked.withLock { $0.count } == 1)
        #expect(await agenda.lines(about: "What's next?", now: now).isEmpty)
    }
}
