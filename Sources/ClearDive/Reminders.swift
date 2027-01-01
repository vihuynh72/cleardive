import DiveCore
import EventKit

/// Puts something on the person's list of reminders, which is on their phone as well. In the app of that name it takes the AI ten
/// clicks. The first time, macOS asks the person whether it may.
@MainActor
final class Reminders {
    static let own = Reminders()
    private lazy var store = EKEventStore()

    /// A day without an hour counts for the whole day. `list` is a name as somebody says it, and without one it is their usual list.
    func add(_ text: String, at time: DateComponents?, to list: String?) async throws {
        let moment = time?.hour == nil ? nil : time.flatMap(Calendar.current.date)
        if let moment, moment < .now { throw DeskError.refused("That time has passed.") }
        do {
            guard try await store.requestFullAccessToReminders() else {
                throw DeskError.refused("Clear Dive may not use Reminders. The person can allow it in System Settings, under Privacy & Security, Reminders.")
            }
            let lists = store.calendars(for: .reminder).filter(\.allowsContentModifications), reminder = EKReminder(eventStore: store)
            if let list {
                guard let i = Self.place(of: list, in: lists.map(\.title)) else {
                    throw DeskError.refused("There is no list called \(list). There are: \(lists.map(\.title).joined(separator: ", "))")
                }
                reminder.calendar = lists[i]
            } else { reminder.calendar = store.defaultCalendarForNewReminders() ?? lists.first }
            (reminder.title, reminder.dueDateComponents) = (text, time)
            if let moment { reminder.addAlarm(EKAlarm(absoluteDate: moment)) }
            try store.save(reminder, commit: true)
        } catch let error where !(error is DeskError) {
            throw DeskError.refused("Reminders did not take it. \(error.localizedDescription)")
        }
    }

    /// "Shopping" is the list "Shopping list 🛒" too, and the other way round.
    static func place(of name: String, in lists: [String]) -> Int? {
        lists.firstIndex { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }
            ?? lists.firstIndex { !$0.isEmpty && ($0.localizedCaseInsensitiveContains(name) || name.localizedCaseInsensitiveContains($0)) }
    }
}
