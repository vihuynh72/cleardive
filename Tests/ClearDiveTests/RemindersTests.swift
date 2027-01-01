import DiveCore
import Foundation
import Testing
@testable import ClearDive

@MainActor @Suite struct RemindersTests {
    @Test(arguments: [("shopping", 1), ("Shopping list", 1), ("the groceries list", 2), ("Home", 3), ("work", nil), ("Reminders", 0)] as [(String, Int?)])
    func findsTheListThatIsMeant(name: String, place: Int?) {
        #expect(Reminders.place(of: name, in: ["Reminders", "Shopping list", "Groceries", "home", ""]) == place)
    }

    /// Before macOS is asked for anything.
    @Test func whatHasPassedCannotRing() async {
        let past = DateComponents(calendar: .current, year: 2020, month: 1, day: 1, hour: 9, minute: 0)
        await #expect(throws: DeskError.refused("That time has passed.")) { try await Reminders().add("Water the plants", at: past, to: nil) }
    }
}
