import DiveCore
import Foundation
import Testing
@testable import ClearDive

@MainActor @Suite(.onAScreen) struct RunnerTests {
    let recorder = HandsTests.Recorder()
    let runner: Runner

    init() {
        runner = Runner(gate: recorder.gate, hands: Hands(pretending: recorder.gate, output: recorder.take), watch: nil)
    }

    @Test func aStopEndsWhatWouldGoOnForever() async throws {
        let ticket = runner.ticket()
        let work = Task {
            try await runner.keepRunning(every: .milliseconds(2), ticket: ticket) { .scroll(dx: 0, dy: 10) }
        }
        while recorder.all.count < 5 { try await Task.sleep(for: .milliseconds(1)) }
        runner.stop()
        let sent = recorder.all.count
        await #expect(throws: ActionError.stopped) { try await work.value }
        // The one that was on its way may still arrive.
        #expect(recorder.all.count <= sent + 1)
    }

    @Test func requestsTakeTurns() async throws {
        let ticket = runner.ticket()
        async let first: Void = runner.run([.type("aaaa"), .type("aaaa")], ticket: ticket)
        async let second: Void = runner.run([.press(try KeyChord("cmd+z"))], ticket: ticket)
        _ = try await (first, second)
        let commands = recorder.all.map { $0.flags.contains(.maskCommand) }
        // Everything with Command held comes in one block, not between the letters.
        #expect(commands.first == false || commands.last == false)
        #expect(zip(commands, commands.dropFirst()).count(where: { $0 != $1 }) <= 2)
    }
}
