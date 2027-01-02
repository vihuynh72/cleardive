import Foundation

/// How hard a request is. That decides how much thought goes into it, and who helps.
public enum Level: Int, Comparable, Sendable {
    /// One or two steps, then some, then several parts, and at last those where a mistake is expensive.
    case simple, medium, hard, severe

    public static func < (one: Level, other: Level) -> Bool { one.rawValue < other.rawValue }

    init?(_ word: String) {
        guard let number = ["simple", "medium", "hard", "severe"].firstIndex(of: word.lowercased().trimmingCharacters(in: .punctuationCharacters)) else { return nil }
        self.init(rawValue: number)
    }
}

/// How much a model thinks before it answers.
public enum Effort: String, CaseIterable, Comparable, Sendable {
    case medium, high, xhigh

    public static func < (one: Effort, other: Effort) -> Bool { allCases.firstIndex(of: one)! < allCases.firstIndex(of: other)! }

    /// What a question to the thinker takes. A program or a longer text has to be right at the first go.
    init(for question: String, at level: Level) {
        let isLarge = question.contains(#/(?i)\b(?:program|code|script|page|website|game|quiz|chart|essay|speech|story|why|wrong|fails?|failing|broken)\b/#)
        self = level > .medium || isLarge ? .high : .medium
    }
}

/// Who stands by the one that works the screen. Without them it goes on as well as it can.
public struct Team: Sendable {
    /// Says within a second or two whether something is done.
    let judge: (any DriverSource)?
    /// The strongest one, by how much it thinks. It writes the plan.
    public let advisers: [Effort: any DriverSource]

    public init(judge: (any DriverSource)? = nil, advisers: [Effort: any DriverSource] = [:]) { (self.judge, self.advisers) = (judge, advisers) }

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
