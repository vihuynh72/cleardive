import DiveCore
import Foundation

/// A stronger model that thinks about something while the quick one goes on. It keeps the conversation, so that "make it darker"
/// needs no explanation, neither for the second question of a request nor for the next request.
actor Advice {
    private let rest: Duration
    private var driver: (any Driver)?, effort = Effort.medium
    private var ending: Task<Void, Never>?

    /// After so long without a question it forgets what was said.
    init(rest: Duration = .seconds(600)) { self.rest = rest }

    deinit { driver?.end() }

    /// `source` is for a new conversation. Nil when there is nobody to ask.
    /// Somebody who thinks more takes over the conversation, and never somebody who thinks less.
    func answer(_ question: String, _ picture: Data?, from source: (any DriverSource)?, effort: Effort = .medium) async throws -> AsyncThrowingStream<String, Error> {
        guard let source else { throw DriverError.missing("There is nobody to ask.") }
        ending?.cancel()
        if driver?.isRunning != true || effort > self.effort {
            driver?.end()
            (driver, self.effort) = (try await source.next(), effort)
        }
        ending = Task { [rest] in
            try? await Task.sleep(for: rest)
            if !Task.isCancelled { forget() }
        }
        return driver!.look(question, picture: picture)
    }

    private func forget() {
        driver?.end()
        driver = nil
    }
}
