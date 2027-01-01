import DiveCore
import Foundation
import Testing
@testable import ClearDive

@MainActor @Suite struct RemindersTests {
    @Test(arguments: [("shopping", 1), ("Shopping list", 1), ("the groceries list", 2), ("Home", 3), ("work", nil), ("Reminders", 0)] as [(String, Int?)])
    func findsTheListThatIsMeant(name: String, place: Int?) {
        #expect(Reminders.place(of: name, in: ["Reminders", "Shopping list", "Groceries", "home", ""]) == place)
    }

    @Test func tellsWhatIsOpen() throws {
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2027, month: 3, day: 4, hour: 12)))
        func day(_ day: Int, _ hour: Int? = nil) -> DateComponents { DateComponents(calendar: .current, year: 2027, month: 3, day: day, hour: hour, minute: hour.map { _ in 30 }) }
        let lines = Reminders.lines(for: [.init(title: "Buy a lamp", due: nil, list: "Home"), .init(title: "Call the dentist", due: day(4, 17), list: "Reminders"), .init(title: "Pay the rent", due: day(4), list: "Home"),
                                          .init(title: "Send the slides", due: day(4, 9), list: "Work"), .init(title: "Return the book", due: day(2), list: "Home")], now: now)
        #expect(lines.map { $0.replacing("\u{202F}", with: " ") } == [
            "Reminder: Tue, Mar 2 (overdue) | Return the book | list Home", "Reminder: Thu, Mar 4 | Pay the rent | list Home", "Reminder: Thu, Mar 4, 9:30 AM (overdue) | Send the slides | list Work",
            "Reminder: Thu, Mar 4, 5:30 PM | Call the dentist | list Reminders", "Reminder: no day | Buy a lamp | list Home"])
        #expect(Reminders.lines(for: [], now: now) == ["Reminders: none is open"])
    }

    /// Most sentences have nothing to do with them.
    @Test func staysOutOfOtherRequests() async { #expect(await Reminders().lines(about: "open the comments of the top story") == []) }

    /// Before macOS is asked for anything.
    @Test func whatHasPassedCannotRing() async {
        let past = DateComponents(calendar: .current, year: 2020, month: 1, day: 1, hour: 9, minute: 0)
        await #expect(throws: DeskError.refused("That time has passed.")) { try await Reminders().add("Water the plants", at: past, to: nil) }
    }
}
