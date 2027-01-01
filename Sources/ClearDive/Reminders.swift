import DiveCore
import EventKit

/// The person's lists of reminders, which are on their phone as well. In the app of that name a new one takes the AI ten clicks. The
/// first time, macOS asks the person whether it may.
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

    /// What is open: everything when they ask for their reminders, and what is due by then when they ask about their days. This never makes macOS
    /// ask for the permission here, because the words may have been meant for somebody else.
    func lines(about said: String, now: Date = .now) async -> [String] {
        let isAboutThem = said.lowercased().contains(#/\b(?:reminders?|to[ \-]?dos?(?: list)?)\b/#)
        guard isAboutThem || said.lowercased().contains(Agenda.days) else { return [] }
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            return isAboutThem ? ["Reminders: Clear Dive may not read them yet. They are in the app Reminders."] : []
        }
        let end = isAboutThem ? nil : Calendar.current.date(byAdding: .day, value: 7, to: now)
        let open = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        let found: [Open] = await withCheckedContinuation { done in
            store.fetchReminders(matching: open) { all in
                done.resume(returning: (all ?? []).map { Open(title: $0.title ?? "", due: $0.dueDateComponents, list: $0.calendar?.title ?? "") })
            }
        }
        return Self.lines(for: found, now: now)
    }

    struct Open: Sendable { let title: String, due: DateComponents?, list: String }

    /// The next ones first, and those without a day at the end.
    static func lines(for open: [Open], now: Date) -> [String] {
        let sorted = open.map { ($0, $0.due.flatMap(Calendar.current.date)) }.sorted { $0.1 ?? .distantFuture < $1.1 ?? .distantFuture }
        guard !sorted.isEmpty else { return ["Reminders: none is open"] }
        return sorted.prefix(40).map { one, moment in
            let isWholeDay = one.due?.hour == nil, isLate = moment.map { isWholeDay ? $0 < Calendar.current.startOfDay(for: now) : $0 < now } == true
            let day = moment.map { $0.formatted(.dateTime.weekday().month().day()) + (isWholeDay ? "" : ", " + $0.formatted(date: .omitted, time: .shortened)) + (isLate ? " (overdue)" : "") }
            return "Reminder: " + [day ?? "no day", String(one.title.prefix(200)), "list \(one.list)"].joined(separator: " | ")
        } + (sorted.count > 40 ? ["Reminders: \(sorted.count - 40) more in the app Reminders"] : [])
    }

    /// "Shopping" is the list "Shopping list 🛒" too, and the other way round.
    static func place(of name: String, in lists: [String]) -> Int? {
        lists.firstIndex { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }
            ?? lists.firstIndex { !$0.isEmpty && ($0.localizedCaseInsensitiveContains(name) || name.localizedCaseInsensitiveContains($0)) }
    }
}
