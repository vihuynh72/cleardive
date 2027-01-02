import Foundation

/// Who stands by the one that works the screen. Without them it goes on as well as it can.
public struct Team: Sendable {
    /// Says within a second or two whether something is done.
    let judge: (any DriverSource)?

    public init(judge: (any DriverSource)? = nil) { self.judge = judge }

    /// Nil when nobody has answered in time.
    func judge(_ question: String, within limit: Duration) async -> String? {
        guard let judge else { return nil }
        return await withTaskGroup(of: String?.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                guard let driver = try? await judge.next() else { return nil }
                defer { driver.end() }
                let answer = try? await driver.look(question, picture: nil).reduce("", +)
                return Task.isCancelled ? nil : answer?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            return await group.next()!
        }
    }
}
