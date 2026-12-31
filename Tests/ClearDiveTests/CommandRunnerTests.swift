import DiveCore
import Foundation
import Testing
@testable import ClearDive

@MainActor @Suite(.onAScreen) struct CommandRunnerTests {
    let recorder = HandsTests.Recorder()

    @Test func aNewCommandEndsTheOneBefore() async throws {
        let hands = Hands(gate: recorder.gate, output: recorder.take)
        let commands = CommandRunner(runner: Runner(gate: recorder.gate, hands: hands, watch: nil))
        let scrolling = Task { try await commands.run(.keepScrolling(.down)) }
        while recorder.all.count < 5 { try await Task.sleep(for: .milliseconds(1)) }
        try await commands.run(.undo(times: 2))
        await #expect(throws: ActionError.stopped) { try await scrolling.value }
        let keys = recorder.all.drop { $0.type == .scrollWheel || $0.type == .mouseMoved }
        #expect(keys.count(where: { $0.type == .keyDown }) == 2)
        #expect(!keys.contains { $0.type == .scrollWheel })
    }
}
