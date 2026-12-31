import Foundation
import Testing
@testable import ClearDive

@MainActor @Suite(.timeLimit(.minutes(1))) final class AwayTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "away-\(UUID())")
    private var said: String? { try? String(contentsOf: file, encoding: .utf8) }

    deinit { try? FileManager.default.removeItem(at: file) }

    /// `idle` and `hour` are what it finds with each look, and the last one stays.
    private func tell(_ news: String, idle: [TimeInterval], hour: [Int] = [12]) async {
        var idle = idle, hour = hour
        await Away(command: "printf %s \"$NEWS\" > '\(file.path)'", idle: { idle[0] },
                   hour: { defer { if hour.count > 1 { hour.removeFirst() }; if idle.count > 1 { idle.removeFirst() } }; return hour[0] },
                   pause: .milliseconds(5)).tell(news)
    }

    @Test func tellsWhoeverIsAway() async {
        await tell("it's \"done\"; $(rm x)", idle: [400])
        #expect(said == "it's \"done\"; $(rm x)")
    }

    @Test func waitsForTheMorning() async {
        await tell("done", idle: [400], hour: [23, 2, 5, 6])
        #expect(said == "done")
    }

    @Test func leavesWhoeverIsThereAlone() async {
        await tell("done", idle: [5])
        await tell("done", idle: [400, 400, 3], hour: [3])
        #expect(said == nil)
    }
}
