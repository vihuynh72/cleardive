import AppKit
import DiveCore

/// Carries out spoken commands on this Mac.
@MainActor
final class CommandRunner {
    let apps = Apps()
    private let runner: Runner
    /// In pixels a second, while it keeps scrolling.
    private var speed = 600.0

    init(runner: Runner? = nil) { self.runner = runner ?? Runner() }

    func stop() { runner.stop() }

    /// What the notch says. An app gets its real name there, not the one that was heard.
    func summary(of command: Command) -> String {
        guard case .open(let heard) = command, let name = apps.fullName(of: heard) else { return command.summary }
        return Command.open(name).summary
    }

    /// Returns when the command is done. `keepScrolling` ends with `ActionError.stopped`.
    func run(_ command: Command) async throws {
        switch command {
        case .faster: return speed = min(speed * 1.6, 6000)
        case .slower: return speed = max(speed / 1.6, 100)
        default: break
        }
        // One thing at a time: whatever is still going ends before the next thing starts.
        runner.stop()
        let ticket = runner.ticket()
        if let keys = command.keys {
            return try await runner.run(keys.map { .press(try KeyChord($0)) }, ticket: ticket)
        }
        switch command {
        case .scroll(let direction, let distance): try await scroll(direction, distance, ticket)
        case .keepScrolling(let direction): try await keepScrolling(direction, ticket)
        case .open(let name): try await apps.open(name)
        case .lastApp: try await apps.openLast()
        case .volume(let percent): setVolume("output volume \(percent)")
        case .mute: setVolume("output muted true")
        case .unmute: setVolume("output muted false")
        default: break
        }
    }

    // MARK: Scrolling

    private func scroll(_ direction: Command.Direction, _ distance: Command.Distance,
                        _ ticket: Gate.Ticket) async throws {
        let window = frontWindow()
        let pixels = switch distance {
        case .bit: 160.0
        case .normal: 480.0
        // A little less than the window, so that the last lines stay in view.
        case .page: (window?.height ?? 800) * 0.85
        }
        try await runner.run(aim(at: window), ticket: ticket)
        // In steps, because one big jump makes a person lose their place.
        var stepsLeft = 12
        try await runner.keepRunning(every: .milliseconds(10), ticket: ticket) {
            stepsLeft -= 1
            return stepsLeft < 0 ? nil : Self.step(direction, pixels / 12)
        }
    }

    private func keepScrolling(_ direction: Command.Direction, _ ticket: Gate.Ticket) async throws {
        speed = 600
        try await runner.run(aim(at: frontWindow()), ticket: ticket)
        var last = ContinuousClock.now, owed = 0.0
        try await runner.keepRunning(every: .milliseconds(8), ticket: ticket) { [weak self] in
            // By the clock, because a pause always takes a little longer than asked for.
            let now = ContinuousClock.now
            owed += (self?.speed ?? 0) * ((now - last) / .seconds(1))
            last = now
            let pixels = owed.rounded(.down)
            owed -= pixels
            return Self.step(direction, pixels)
        }
    }

    private static func step(_ direction: Command.Direction, _ pixels: Double) -> Action {
        let amount = Int32(pixels.rounded())
        return switch direction {
        case .up: .scroll(dx: 0, dy: -amount)
        case .down: .scroll(dx: 0, dy: amount)
        case .left: .scroll(dx: -amount, dy: 0)
        case .right: .scroll(dx: amount, dy: 0)
        }
    }

    /// macOS scrolls what is under the pointer, so the pointer has to be on the page of the front window.
    private func aim(at window: CGRect?) -> [Action] {
        guard let window, let pointer = CGEvent(source: nil)?.location else { return [] }
        // The top holds tabs and toolbars, and in full screen the notch, where the person has just clicked.
        let page = window.divided(atDistance: min(120, window.height / 3), from: .minYEdge).remainder
        return page.contains(pointer) ? [] : [.move(to: CGPoint(x: page.midX, y: page.midY))]
    }

    /// In global points from the top left, as events are.
    private func frontWindow() -> CGRect? {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let window = windows.first {
            $0[kCGWindowOwnerPID as String] as? pid_t == front && $0[kCGWindowLayer as String] as? Int == 0
        }
        guard let bounds = window?[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds)
    }

    private func setVolume(_ setting: String) {
        NSAppleScript(source: "set volume \(setting)")?.executeAndReturnError(nil)
    }
}
