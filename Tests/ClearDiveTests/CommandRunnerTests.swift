import DiveCore
import Foundation
import Testing
@testable import ClearDive

@MainActor @Suite(.onAScreen) struct CommandRunnerTests {
    let recorder = HandsTests.Recorder()

    /// Three buttons, and where each of them is by now.
    private func numbered(_ names: [String], now: CGRect? = nil) async -> CommandRunner {
        let frames = names.indices.map { CGRect(x: 100, y: 100 + Double($0) * 50, width: 80, height: 30) }
        let panel = AgentCursorTests.Unseen(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        let numbers = Numbers(panel: panel) { now ?? frames[$0 - 1] }
        await numbers.show(zip(names, frames).map { Control(kind: "button", name: $0, frame: $1) }, in: CGRect(x: 0, y: 0, width: 800, height: 600), on: .zero)
        return CommandRunner(runner: Runner(gate: recorder.gate, hands: Hands(pretending: recorder.gate, output: recorder.take), watch: nil), numbers: numbers)
    }
    private var clicks: [CGPoint] { recorder.all.filter { $0.type == .leftMouseDown }.map(\.location) }

    @Test func clicksTheNumberThatWasSaid() async throws {
        let commands = await numbered(["Search", "Close", "Delete"])
        await #expect(throws: ActionError.refused("There is no number 4.")) { try await commands.run(.pick(4)) }
        try await commands.run(.pick(2))
        #expect(clicks == [CGPoint(x: 140, y: 165)] && !commands.numbers.isShown)
        // The page has moved a little in between.
        try await numbered(["Search"], now: CGRect(x: 300, y: 300, width: 80, height: 30)).run(.pick(1))
        #expect(clicks.last == CGPoint(x: 340, y: 315))
    }

    @Test func aFinalOneCanStillBeStopped() async throws {
        for count in [1, 2] {
            let commands = await numbered(["Search", "Close", "Delete"])
            let deleting = Task { try await commands.run(.pick(3, count: count)) }
            try await Task.sleep(for: .milliseconds(200))
            #expect(commands.numbers.isShown)
            commands.stop()
            await #expect(throws: ActionError.stopped) { try await deleting.value }
            #expect(clicks.isEmpty && !commands.numbers.isShown)
        }
        let commands = await numbered(["Search", "Close", "Delete"]), start = ContinuousClock.now
        try await commands.run(.pick(3))
        #expect(clicks.count == 1 && start.duration(to: .now) >= .milliseconds(600))
    }

    /// Behind another window everything stays where it was, and a click would hit what is in front of it.
    @Test func numbersBelongToOneWindow() async throws {
        let commands = await numbered(["Search", "Close"])
        commands.numbers.isInFront = { _ in false }
        await #expect(throws: ActionError.refused("Number 1 is no longer there.")) { try await commands.run(.pick(1)) }
        #expect(clicks.isEmpty)
        let others = await numbered(["Search", "Close"])
        others.numbers.isInFront = { _ in false }
        for _ in 0..<100 where others.numbers.isShown { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!others.numbers.isShown)
    }

    @Test func numbersLeaveWhenThePageMoves() async throws {
        var y = 100.0
        let numbers = Numbers(panel: AgentCursorTests.Unseen(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)) { _ in CGRect(x: 100, y: y, width: 80, height: 30) }
        await numbers.show([Control(kind: "link", name: "Home", frame: CGRect(x: 100, y: 100, width: 80, height: 30))], in: CGRect(x: 0, y: 0, width: 800, height: 600), on: .zero)
        try await Task.sleep(for: .milliseconds(700))
        #expect(numbers.isShown)
        y = 60
        for _ in 0..<100 where numbers.isShown { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!numbers.isShown)
    }

    @Test func aNewCommandEndsTheOneBefore() async throws {
        let hands = Hands(pretending: recorder.gate, output: recorder.take)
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
