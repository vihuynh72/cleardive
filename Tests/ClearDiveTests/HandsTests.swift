import AppKit
import DiveCore
import Synchronization
import Testing
@testable import ClearDive

/// Runs the hands with a recorder in place of macOS, so no event leaves the test.
@MainActor @Suite struct HandsTests {
    final class Recorder: @unchecked Sendable {
        let gate = Gate()
        private let events = Mutex<[CGEvent]>([])
        var stopAfter = Int.max

        func take(_ event: CGEvent) {
            let count = events.withLock { $0.append(event); return $0.count }
            if count == stopAfter { gate.stop() }
        }
        var all: [CGEvent] { events.withLock { $0 } }
        var types: [CGEventType] { all.map(\.type) }
    }

    private func run(_ action: Action, stopAfter: Int = .max) async -> (Recorder, ActionError?) {
        let recorder = Recorder()
        recorder.stopAfter = stopAfter
        let hands = Hands(gate: recorder.gate, output: recorder.take)
        do {
            try await hands.perform(action, ticket: recorder.gate.ticket())
            return (recorder, nil)
        } catch { return (recorder, error as? ActionError) }
    }

    @Test func clicksWhereItWasTold() async {
        let place = CGPoint(x: 320, y: 240)
        let (events, error) = await run(.click(at: place))
        #expect(error == nil)
        #expect(events.types == [.mouseMoved, .leftMouseDown, .leftMouseUp])
        #expect(events.all.allSatisfy { $0.location == place })
        #expect(events.all.allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == HandsMark.value })
    }

    @Test(arguments: 3...10) func aStoppedDragLetsGoWhereItGotTo(step: Int) async {
        let (events, error) = await run(.drag(from: .zero, to: CGPoint(x: 1000, y: 0)), stopAfter: step)
        #expect(error == .stopped)
        #expect(events.types.last == .leftMouseUp)
        #expect(events.all.count == step + 1)
        #expect(events.all[step].location == events.all[step - 1].location)
    }

    @Test func aStopWhileTypingLeavesNoKeyDown() async {
        let (events, error) = await run(.type(String(repeating: "a", count: 2000)), stopAfter: 21)
        #expect(error == .stopped)
        #expect(events.types.count(where: { $0 == .keyDown }) == events.types.count(where: { $0 == .keyUp }))
        #expect(events.all.count == 22)
    }

    @Test func holdsModifiersAroundTheKeyAndLetsThemGo() async throws {
        let (events, _) = await run(.press(try KeyChord("cmd+shift+up")))
        #expect(events.types == [.flagsChanged, .flagsChanged, .keyDown, .keyUp, .flagsChanged, .flagsChanged])
        #expect(events.all[2].flags.isSuperset(of: [.maskCommand, .maskShift]))
        #expect(events.all.last!.flags.isDisjoint(with: [.maskCommand, .maskShift]))
    }

    @Test func anOldTicketDoesNothing() async {
        let recorder = Recorder()
        let ticket = recorder.gate.ticket()
        recorder.gate.stop()
        let hands = Hands(gate: recorder.gate, output: recorder.take)
        await #expect(throws: ActionError.stopped) { try await hands.perform(.type("late"), ticket: ticket) }
        #expect(recorder.all.isEmpty)
    }
}
