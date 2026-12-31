import AppKit
import Testing
@testable import ClearDive

/// Without a screen Core Animation does not say where things are.
@MainActor @Suite(.enabled(if: !NSScreen.screens.isEmpty)) struct AgentCursorTests {
    /// Never comes on screen. Core Animation still works out where everything in it is.
    final class Unseen: NSPanel {
        override func orderFrontRegardless() {}
    }

    private func make(reducesMotion: Bool = false) -> AgentCursor {
        _ = NSApplication.shared
        let panel = Unseen(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        return AgentCursor(panel: panel, reducesMotion: { reducesMotion })
    }

    /// Where it is seen at this moment, to a thousandth of a point, because its way adds up with a little rounding.
    private func seen(_ agent: AgentCursor) throws -> CGPoint {
        CATransaction.flush()
        let place = try #require(agent.cursor.presentation()).position
        return CGPoint(x: (place.x * 1000).rounded() / 1000, y: (place.y * 1000).rounded() / 1000)
    }

    @Test func isThereWhenItSaysSo() async throws {
        let agent = make()
        try await agent.glide(to: CGPoint(x: 100, y: 300))
        try await agent.glide(to: CGPoint(x: 800.4, y: 300.6))
        #expect(try abs(seen(agent).x - 800) < 3)
        #expect(agent.cursor.position == CGPoint(x: 800, y: 301))
    }

    @Test func aGlideTakesFrom90To220Milliseconds() {
        #expect(AgentCursor.time(for: 0) == 0.09)
        #expect(AgentCursor.time(for: 3000) == 0.22)
    }

    @Test func aNewTargetOnTheWayDoesNotMakeItJump() async throws {
        let agent = make()
        try await agent.glide(to: CGPoint(x: 100, y: 300))
        let first = Task { try await agent.glide(to: CGPoint(x: 900, y: 300)) }
        try await Task.sleep(for: .milliseconds(60))
        // Time stands still from here, so that nothing but the new target can move it.
        (agent.stage.speed, agent.stage.timeOffset) = (0, CACurrentMediaTime())
        let before = try seen(agent)
        let second = Task { try await agent.glide(to: CGPoint(x: 400, y: 700)) }
        await Task.yield()
        #expect(agent.cursor.position == CGPoint(x: 400, y: 700))
        #expect(try seen(agent) == before)
        agent.stage.timeOffset += 1
        #expect(try seen(agent) == CGPoint(x: 400, y: 700))
        _ = try await (first.value, second.value)
    }

    @Test func saysWhenItIsCalledOffOnTheWay() async throws {
        let agent = make()
        try await agent.glide(to: CGPoint(x: 100, y: 300))
        let glide = Task { try await agent.glide(to: CGPoint(x: 900, y: 300)) }
        glide.cancel()
        await #expect(throws: CancellationError.self) { try await glide.value }
    }

    @Test func aSquareOpensWhereItIs() async throws {
        let agent = make(), place = CGPoint(x: 400, y: 300)
        try await agent.glide(to: place)
        agent.press()
        #expect(agent.square.position == place && agent.square.animation(forKey: "press") != nil)
    }

    @Test func withReducedMotionItIsThereAtOnce() async throws {
        let agent = make(reducesMotion: true)
        for place in [CGPoint(x: 100, y: 300), CGPoint(x: 900, y: 300)] {
            let glide = Task { try await agent.glide(to: place) }
            await Task.yield()
            #expect(try seen(agent) == place)
            try await glide.value
        }
    }

    @Test func showsWhomItWaitsFor() {
        let agent = make(), atWork = (agent.face.fillColor, agent.face.strokeColor)
        agent.show(.waits)
        #expect((agent.face.strokeColor, agent.face.fillColor) == atWork && agent.cursor.opacity == 1)
        agent.show(.rests)
        #expect(agent.face.strokeColor == atWork.0 && agent.cursor.opacity == 0.5)
        agent.show(.works)
        #expect((agent.face.fillColor, agent.face.strokeColor) == atWork && agent.cursor.opacity == 1)
    }

    @Test func comesOutOfTheNotch() async throws {
        let agent = make()
        // Time stands still, so that it is seen where it starts.
        (agent.stage.speed, agent.stage.timeOffset) = (0, CACurrentMediaTime())
        let glide = Task { try await agent.glide(to: CGPoint(x: 100, y: 300)) }
        await Task.yield()
        #expect(try seen(agent) == CGPoint(x: NSScreen.screens[0].frame.width / 2, y: 0))
        #expect(agent.stage.opacity == 1)
        try await glide.value
        agent.hide()
        #expect(agent.stage.opacity == 0)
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
        #expect(panel.level > .popUpMenu)
        #expect(panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]))
    }
}
