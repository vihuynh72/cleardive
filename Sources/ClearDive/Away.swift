import AppKit

/// Tells somebody who is not at the Mac that a job is over, by a command that they have set up for it. The command gets the
/// news as `NEWS`:
/// `defaults write app.cleardive.ClearDive awayCommand 'send-me "$NEWS"'`
@MainActor
struct Away {
    var command = UserDefaults.standard.string(forKey: "awayCommand")
    var idle: () -> TimeInterval = { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!) }
    var hour: () -> Int = { Calendar.current.component(.hour, from: .now) }
    var pause = Duration.seconds(30)

    /// Returns once it is sent, or no longer needed because the person is there and sees it themselves.
    func tell(_ news: String) async {
        guard let command else { return }
        // Not after a minute of reading, and not at night.
        while idle() < 300 || !(6..<22).contains(hour()) {
            guard idle() > 60, (try? await Task.sleep(for: pause)) != nil else { return }
        }
        _ = await Shell.run(command, in: .homeDirectory, adding: ["NEWS": news], limit: .seconds(60))
    }
}
