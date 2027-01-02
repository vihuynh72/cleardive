import DiveCore
import Foundation
import Synchronization
import Testing
@testable import ClearDive

@Suite struct AdviceTests {
    private final class Friend: DriverSource, Driver {
        let state = Mutex((isRunning: true, asked: [String]()))
        var isRunning: Bool { state.withLock { $0.isRunning } }
        func warmUp() async {}
        func next() async throws -> any Driver { self }
        func end() { state.withLock { $0.isRunning = false } }
        func look(_ message: String, picture: Data?) -> AsyncThrowingStream<String, Error> {
            state.withLock { $0.asked.append(message) }
            return AsyncThrowingStream { $0.finish() }
        }
    }

    /// The second question goes to whoever has answered the first one, also when it belongs to another request.
    @Test func staysWithTheOneWhoKnowsAlready() async throws {
        let advice = Advice(), friends = [Friend(), Friend(), Friend()]
        _ = try await advice.answer("a house", nil, from: friends[0])
        _ = try await advice.answer("make it darker", nil, from: friends[1])
        #expect(friends.map { $0.state.withLock { $0.asked } } == [["a house", "make it darker"], [], []])
        // Its process has ended by itself.
        friends[0].end()
        _ = try await advice.answer("and larger", nil, from: friends[2])
        #expect(friends.map { $0.state.withLock { $0.asked.count } } == [2, 0, 1])
        await #expect(throws: DriverError.self) { _ = try await advice.answer("and now?", nil, from: nil) }
    }

    @Test func goesUpAndNotDown() async throws {
        let advice = Advice(), friends = [Friend(), Friend(), Friend()]
        for (friend, effort) in zip(friends, [Effort.medium, .high, .medium]) { _ = try await advice.answer("a house", nil, from: friend, effort: effort) }
        #expect(friends.map { $0.state.withLock { $0.asked.count } } == [1, 2, 0] && !friends[0].isRunning)
    }

    @Test func forgetsAfterAWhile() async throws {
        let advice = Advice(rest: .milliseconds(20)), friend = Friend()
        _ = try await advice.answer("a house", nil, from: friend)
        for _ in 0..<300 where friend.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!friend.isRunning)
    }
}
