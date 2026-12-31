import AppKit
import DiveCore
import Testing
@testable import ClearDive

/// Without a screen Core Animation does not say where things are.
@MainActor @Suite(.enabled(if: !NSScreen.screens.isEmpty)) final class AgentCursorTests {
    /// Never comes on screen. Core Animation still works out where everything in it is.
    final class Unseen: NSPanel {
        private(set) var isUp = false
        override var isVisible: Bool { isUp }
        override func orderFrontRegardless() { isUp = true }
        override func orderOut(_ sender: Any?) { isUp = false }
    }

    private let notch = NotchModel()
    private let panel = Unseen(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    /// Stands still until a test moves it on, so that nothing depends on how busy the Mac is.
    private var time = 1000.0

    private func make(reducesMotion: Bool = false) -> AgentCursor {
        _ = NSApplication.shared
        notch.layout = NotchLayout(screenWidth: 1512, left: 663.5, right: 663.5, inset: 32, menuBar: 33)
        notch.top = CGPoint(x: 756, y: 0)
        let agent = AgentCursor(notch: notch, panel: panel, clock: { [unowned self] in time }, reducesMotion: { reducesMotion })
        agent.stage.speed = 0
        return agent
    }

    /// Lets it set out, and comes back at that moment.
    private func send(_ agent: AgentCursor, to point: CGPoint) async -> Task<Void, Error> {
        let glide = Task { try await agent.glide(to: point) }
        await Task.yield()
        return glide
    }

    /// What it looks like at a time, counted from now.
    private func seen(_ layer: CAShapeLayer, in agent: AgentCursor, after wait: TimeInterval = 0) throws -> CGRect {
        agent.stage.timeOffset = time + wait
        CATransaction.flush()
        let layer = try #require(layer.presentation()), box = try #require(layer.path).boundingBoxOfPath
        return box.offsetBy(dx: layer.position.x, dy: layer.position.y)
    }

    private func isClose(_ a: CGRect, _ b: CGRect, within most: CGFloat = 0.01) -> Bool {
        zip([a.minX, a.minY, a.width, a.height], [b.minX, b.minY, b.width, b.height]).allSatisfy { abs($0 - $1) < most }
    }

    private func arrow(at x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: x, y: y, width: 18.25, height: 18.25) }

    /// Meanwhile its time goes on.
    private func soon(_ isTrue: () -> Bool) async -> Bool {
        for _ in 0..<400 where !isTrue() {
            time += 0.005
            try? await Task.sleep(for: .milliseconds(5))
        }
        return isTrue()
    }

    @Test func leavesTheNotchAsItsCornerAndComesHomeAsThat() async throws {
        let agent = make(), glide = await send(agent, to: CGPoint(x: 100, y: 300))
        #expect(notch.isCornerOut && agent.cursor.opacity == 1)
        #expect(try isClose(seen(agent.cursor, in: agent), notch.corner))
        #expect(try isClose(seen(agent.cursor, in: agent, after: 1), arrow(at: 100, 300)))
        // It drops before it turns, and comes home from below, so that it never crosses the words.
        func isBelow(_ box: CGRect) -> Bool { box.minY - notch.corner.minY > 4 * abs(box.minX - notch.corner.minX) }
        #expect(try isBelow(seen(agent.cursor, in: agent, after: 0.03)))
        try await glide.value

        // The notch has another size by then.
        time += 1
        agent.comeHome()
        notch.state = .did("The comments are open")
        // The size counts that it has one turn later.
        await Task.yield()
        #expect(notch.isCornerOut)
        #expect(try isClose(seen(agent.cursor, in: agent), arrow(at: 100, 300)))
        #expect(try isClose(seen(agent.cursor, in: agent, after: 1), notch.corner))
        let time = try #require(agent.cursor.animation(forKey: "position")).duration
        #expect(try isBelow(seen(agent.cursor, in: agent, after: time - 0.03)))
        #expect(await soon { !notch.isCornerOut && agent.cursor.opacity == 0 && !panel.isUp })
    }

    @Test func isThereWhenItSaysSo() async throws {
        let agent = AgentCursor(notch: notch, panel: panel, reducesMotion: { false })
        try await agent.glide(to: CGPoint(x: 100, y: 300))
        try await agent.glide(to: CGPoint(x: 800.4, y: 300.6))
        CATransaction.flush()
        #expect(try abs(#require(agent.cursor.presentation()).position.x - 800) < 3)
        #expect(agent.cursor.position == CGPoint(x: 800, y: 301))
    }

    @Test func aGlideTakesFrom90To220Milliseconds() {
        #expect(AgentCursor.time(for: 0) == 0.09)
        #expect(AgentCursor.time(for: 3000) == 0.22)
    }

    /// Neither on its way to another place, nor when it is called back on its way home.
    @Test(arguments: [false, true]) func aNewTargetOnTheWayDoesNotMakeItJump(isGoingHome: Bool) async throws {
        let agent = make()
        _ = try await send(agent, to: CGPoint(x: 100, y: 300)).value
        time += 1
        let first = isGoingHome ? nil : await send(agent, to: CGPoint(x: 900, y: 300))
        if isGoingHome {
            agent.comeHome()
            await Task.yield()
        }
        time += 0.12
        let before = try [agent.cursor, agent.line[0]].map { try seen($0, in: agent) }
        #expect(before[0].minX > 110 && before[1].width > 10)
        let second = await send(agent, to: CGPoint(x: 400, y: 700))
        let after = try [agent.cursor, agent.line[0]].map { try seen($0, in: agent) }
        #expect(isClose(before[0], after[0], within: 1) && isClose(before[1], after[1], within: 1))
        #expect(try isClose(seen(agent.cursor, in: agent, after: 1), arrow(at: 400, 700)))
        // It was on its way home, but now it has something to do.
        _ = try await (first?.value, second.value)
        try await Task.sleep(for: .milliseconds(100))
        #expect(notch.isCornerOut && agent.cursor.opacity == 1)
    }

    @Test func whatWasCalledOffDoesNotArrive() async throws {
        let agent = make(), late = Task { try await agent.glide(to: CGPoint(x: 100, y: 300)) }
        late.cancel()
        await #expect(throws: CancellationError.self) { try await late.value }
        #expect(!notch.isCornerOut)
        let glide = Task { try await agent.glide(to: CGPoint(x: 900, y: 300)) }
        // In the turn after it has set out. On a busy Mac it could have arrived by the time this test gets on.
        Task { glide.cancel() }
        await #expect(throws: CancellationError.self) { try await glide.value }
        #expect(notch.isCornerOut)
    }

    @Test func aStopMakesItVanishAtOnce() async throws {
        let agent = make()
        _ = await send(agent, to: CGPoint(x: 100, y: 300))
        agent.press()
        // Whoever stops the work also ends it, which would bring the cursor home.
        agent.comeHome()
        notch.state = .stopped()
        #expect(!notch.isCornerOut && agent.cursor.opacity == 0)
        #expect(([agent.cursor, agent.square] + agent.line).allSatisfy { $0.animationKeys() == nil })
        // The click was on its way already.
        agent.press()
        #expect(await soon { !panel.isUp })
        #expect(!notch.isCornerOut && agent.cursor.animationKeys() == nil && agent.square.animationKeys() == nil)
        // The next one leaves the notch again.
        _ = await send(agent, to: CGPoint(x: 100, y: 300))
        #expect(notch.isCornerOut && agent.cursor.opacity == 1)
        #expect(try isClose(seen(agent.cursor, in: agent), notch.corner))
    }

    /// Without a microphone the answer is typed.
    @Test(arguments: [NotchState.asking("Which Sam?"), .typing("Which Sam?")]) func aQuestionBringsItHome(_ question: NotchState) async {
        let agent = make()
        _ = await send(agent, to: CGPoint(x: 100, y: 300))
        notch.state = question
        #expect(await soon { !notch.isCornerOut })
        #expect(agent.cursor.position == notch.corner.origin)
        // The work can end at the moment it arrives.
        agent.comeHome()
        #expect(await soon { !panel.isUp })
        #expect(agent.cursor.opacity == 0)
    }

    /// There is work that needs no cursor.
    @Test func thePanelGoesWithTheWork() async {
        let agent = make()
        agent.getReady()
        #expect(panel.isUp && !notch.isCornerOut)
        agent.comeHome()
        #expect(await soon { !panel.isUp })
    }

    @Test func withReducedMotionNothingTravels() async throws {
        let agent = make(reducesMotion: true)
        for x in [100.0, 900] {
            _ = await send(agent, to: CGPoint(x: x, y: 300))
            #expect(try isClose(seen(agent.cursor, in: agent), arrow(at: x, 300)) && notch.isCornerOut)
        }
        agent.comeHome()
        #expect(await soon { !notch.isCornerOut })
        #expect(agent.cursor.position == CGPoint(x: 900, y: 300) && agent.line.allSatisfy { $0.animationKeys() == nil })
    }

    @Test func pullsALineOnlyOnLongWays() async throws {
        let agent = make()
        // A short way out has one, and so has what follows before its end is there.
        for (wait, x, hasLine) in [(0.0, 800.0, true), (0.2, 700, true), (1, 600, false), (1, 300, true)] {
            time += wait
            _ = await send(agent, to: CGPoint(x: x, y: 60))
            #expect(agent.line.allSatisfy { ($0.animation(forKey: "path")?.beginTime == time) == hasLine }, "\(x)")
        }
    }

    @Test func showsWhomItWaitsFor() async throws {
        let agent = make()
        // The notch still has it, and shows that itself.
        agent.show(.waits)
        #expect(agent.cursor.opacity == 0)
        _ = await send(agent, to: CGPoint(x: 100, y: 300))
        let atWork = (agent.face.fillColor, agent.face.strokeColor)
        agent.show(.waits)
        #expect((agent.face.strokeColor, agent.face.fillColor) == atWork && agent.cursor.opacity == 1)
        agent.show(.rests)
        #expect(agent.face.strokeColor == atWork.0 && agent.cursor.opacity == 0.5)
        agent.comeHome()
        #expect(await soon { !notch.isCornerOut })
        #expect((agent.face.fillColor, agent.face.strokeColor) == atWork)
    }

    @Test func aSquareClosesInBeforeACarefulClickAndOpensWithIt() async throws {
        let agent = make()
        _ = await send(agent, to: CGPoint(x: 400, y: 300))
        let notice = Task { try await agent.closeIn(for: .milliseconds(600)) }
        await Task.yield()
        #expect(try isClose(seen(agent.square, in: agent), CGRect(x: 368.5, y: 268.5, width: 63, height: 63)))
        #expect(try isClose(seen(agent.square, in: agent, after: 0.599), CGRect(x: 385.5, y: 285.5, width: 29, height: 29), within: 0.1))
        // What is called off leaves nothing behind.
        notice.cancel()
        await #expect(throws: CancellationError.self) { try await notice.value }
        #expect(agent.square.animationKeys() == nil)
        agent.press()
        #expect(try seen(agent.square, in: agent).width == 13 && seen(agent.square, in: agent, after: 0.239).width > 30)
    }

    @Test func countsFromTheTopOnEveryScreen() {
        // The second screen stands above the first one, a little to the left.
        let second = CGRect(x: -400, y: 982, width: 1920, height: 1080)
        #expect(AgentCursor.area(of: second, top: 982) == CGRect(x: -400, y: -1080, width: 1920, height: 1080))
        let agent = make()
        agent.stage.bounds = CGRect(x: -400, y: -1080, width: 1920, height: 1080)
        #expect(agent.stage.convert(CGPoint(x: -390, y: -1060), to: agent.stage.superlayer) == CGPoint(x: 10, y: 1060))
    }

    @Test func thePanelIsNeverInTheWay() {
        _ = NSApplication.shared
        let panel = AgentCursor.sheet()
        #expect(panel.ignoresMouseEvents && !panel.canBecomeKey)
        // Below the notch, or the line would cross its words.
        #expect(panel.level > .popUpMenu && panel.level < .screenSaver)
        #expect(panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]))
    }
}
