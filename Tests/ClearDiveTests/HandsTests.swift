import AppKit
import DiveCore
import Synchronization
import Testing
@testable import ClearDive

extension Hands {
    /// They ask nothing of this Mac, so it makes no difference what the person does there meanwhile.
    @MainActor convenience init(pretending gate: Gate, output: @escaping (CGEvent) -> Void, board: NSPasteboard = .general) {
        self.init(gate: gate, output: output, pointerPlace: { .zero }, isHeld: { false }, isAtAPassword: { false }, board: board)
    }
}

/// Runs the hands with a recorder in place of macOS, so no event leaves the test.
@MainActor @Suite(.onAScreen) struct HandsTests {
    final class Recorder: @unchecked Sendable {
        let gate = Gate()
        private let events = Mutex<[CGEvent]>([])
        var stopAfter = Int.max

        func take(_ event: CGEvent) {
            let count = events.withLock { $0.append(event); return $0.count }
            if count == stopAfter { gate.stop() }
            time = .now
            if event.type == .leftMouseUp { travelled = CGVector(dx: travelled.dx + push.dx, dy: travelled.dy + push.dy) }
        }
        var all: [CGEvent] { events.withLock { $0 } }
        var types: [CGEventType] { all.map(\.type) }

        /// Where the person has left the pointer, and by how much they move it after a click.
        static let home = CGPoint(x: 700, y: 500)
        var push = CGVector.zero
        private(set) var travelled = CGVector.zero
        var isHeld = false, isAtAPassword = { false }
        /// How often macOS still says that a button is down after a click.
        var echo = 0

        func held() -> Bool {
            echo -= 1
            return isHeld || echo >= 0
        }
        private var time: ContinuousClock.Instant?

        /// The pretend macOS needs 50 ms until it says the right thing.
        func pointer() -> CGPoint? {
            guard let time else { return Self.home }
            return time.duration(to: .now) < .milliseconds(50) ? CGPoint(x: -1, y: -1) : all.last?.location
        }
    }

    private func hands(_ recorder: Recorder, board: NSPasteboard = .general) -> Hands {
        Hands(gate: recorder.gate, output: recorder.take, pointerPlace: recorder.pointer, travelled: { recorder.travelled },
              isHeld: recorder.held, isAtAPassword: recorder.isAtAPassword, board: board)
    }

    private func run(_ action: Action, stopAfter: Int = .max, givingPointerBack: Bool = false,
                     push: CGVector = .zero) async -> (Recorder, ActionError?) {
        let recorder = Recorder()
        (recorder.stopAfter, recorder.push) = (stopAfter, push)
        do {
            try await hands(recorder).perform(action, ticket: recorder.gate.ticket(), givingPointerBack: givingPointerBack)
            return (recorder, nil)
        } catch { return (recorder, error as? ActionError) }
    }

    /// A text that no app takes stays on the clipboard for the app's own Paste, and the person gets theirs back at the end.
    @Test(.withAClipboard) func keepsATextThatNobodyTook() async throws {
        let board = NSPasteboard.own(), recorder = Recorder()
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("my own", forType: .string)
        let hands = hands(recorder, board: board)
        await #expect(throws: ActionError.self) { try await hands.perform(.paste(Answer.Text("long")), ticket: recorder.gate.ticket()) }
        #expect(board.string(forType: .string) == "long" && recorder.all.contains { $0.flags.contains(.maskCommand) })
        hands.giveClipboardBack()
        for _ in 0..<100 where board.string(forType: .string) != "my own" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(board.string(forType: .string) == "my own")
    }

    /// A Copy button, and every text field of the app, use the clipboard while the hands paste. Two threads in it at once bring the app down,
    /// so this has a process of its own.
    @Test(.withAClipboard) func theRestOfTheAppUsesTheClipboardToo() async {
        await #expect(processExitsWith: .success) { try await HandsTests.pasteWhileTheAppCopies() }
    }

    private static func pasteWhileTheAppCopies() async throws {
        let board = NSPasteboard.own(), gate = Gate()
        defer { board.releaseGlobally() }
        // Many hands, because a single paste rarely meets the other thread.
        var busy = 12
        for _ in 0..<busy {
            let hands = Hands(pretending: gate, output: { _ in }, board: board)
            Task {
                for _ in 0..<6 { try? await hands.perform(.paste(Answer.Text("Text")), ticket: gate.ticket()) }
                busy -= 1
            }
        }
        while busy > 0 {
            for _ in 0..<20 { _ = (board.types, board.string(forType: .string)) }
            await Task.yield()
        }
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

    /// Between the cells of a table and the fields of a form only the keys do it.
    @Test func pressesTabAndReturnInsideAText() async {
        let (events, _) = await run(.type("a\tb\n"))
        #expect(events.all.filter { $0.type == .keyDown }.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [0, 48, 0, 36])
    }

    @Test func writesNothingIntoAPasswordField() async throws {
        let board = NSPasteboard.own(), recorder = Recorder()
        defer { board.releaseGlobally() }
        recorder.isAtAPassword = { true }
        for action in [Action.type("secret"), .paste(Answer.Text("secret"))] {
            await #expect(throws: ActionError.self) { try await hands(recorder, board: board).perform(action, ticket: recorder.gate.ticket()) }
        }
        #expect(recorder.all.isEmpty)
        // In a form it can be the field after Tab.
        let form = Recorder(), isTab = { (event: CGEvent) in event.getIntegerValueField(.keyboardEventKeycode) == 48 }
        form.isAtAPassword = { [unowned form] in form.all.contains(where: isTab) }
        await #expect(throws: ActionError.self) { try await hands(form).perform(.type("a\tsecret"), ticket: form.gate.ticket()) }
        #expect(form.all.last.map(isTab) == true)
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
        let hands = hands(recorder)
        await #expect(throws: ActionError.stopped) { try await hands.perform(.type("late"), ticket: ticket) }
        await #expect(throws: ActionError.stopped) {
            try await hands.perform(.click(at: .zero), ticket: ticket, givingPointerBack: true)
        }
        #expect(recorder.all.isEmpty)
    }

    // MARK: Giving the pointer back

    @Test(arguments: [Action.click(at: CGPoint(x: 320, y: 240)), .drag(from: .zero, to: CGPoint(x: 90, y: 60)),
                      .scroll(dx: 0, dy: 50, at: CGPoint(x: 320, y: 240))])
    func givesThePointerBack(after action: Action) async {
        let (events, error) = await run(action, givingPointerBack: true)
        #expect(error == nil)
        // Only behind the click, which it would otherwise get in the way of.
        #expect([.leftMouseUp, .scrollWheel].contains(events.types.dropLast().last))
        #expect(events.types.last == .mouseMoved)
        #expect(events.all.last?.location == Recorder.home)
    }

    @Test func whatThePersonMovesDuringAClickCounts() async {
        let (events, _) = await run(.click(at: .zero), givingPointerBack: true, push: CGVector(dx: 12, dy: -5))
        #expect(events.all.last?.location == CGPoint(x: 712, y: 495))
    }

    @Test func aStoppedDragGivesThePointerBackToo() async {
        let (events, error) = await run(.drag(from: .zero, to: CGPoint(x: 90, y: 60)), stopAfter: 5, givingPointerBack: true)
        #expect(error == .stopped)
        #expect(events.types.suffix(2) == [.leftMouseUp, .mouseMoved])
        #expect(events.all.last?.location == Recorder.home)
    }

    @Test(arguments: [Action.type("a"), .press(.escape), .scroll(dx: 0, dy: 50)])
    func leavesThePointerAlone(for action: Action) async {
        let (events, _) = await run(action, givingPointerBack: true)
        #expect(!events.types.contains(.mouseMoved))
    }

    /// macOS needs a moment until it says where the pointer is after it was given back.
    @Test func severalClicksInARowLeaveThePointerWhereItWas() async throws {
        let recorder = Recorder(), hands = hands(recorder)
        recorder.push = CGVector(dx: 1, dy: 0)
        for x in [100, 690, 1600] {
            try await hands.perform(.click(at: CGPoint(x: x, y: 510)), ticket: recorder.gate.ticket(), givingPointerBack: true)
        }
        let moves = recorder.all.filter { $0.type == .mouseMoved }.map(\.location.x)
        #expect(moves == [100, 701, 690, 702, 1600, 703])
    }

    @Test func nothingIsDoneWhileThePersonHoldsAButton() async throws {
        let recorder = Recorder(), hands = hands(recorder), click = Action.click(at: .zero)
        recorder.isHeld = true
        await #expect(throws: ActionError.stopped) {
            try await hands.perform(click, ticket: recorder.gate.ticket(), givingPointerBack: true)
        }
        #expect(recorder.all.isEmpty)
        // Its own last click can still echo.
        (recorder.isHeld, recorder.echo) = (false, 3)
        try await hands.perform(click, ticket: recorder.gate.ticket(), givingPointerBack: true)
        #expect(!recorder.all.isEmpty)
    }
}
