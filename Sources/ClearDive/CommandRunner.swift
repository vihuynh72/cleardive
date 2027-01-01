import AppKit
import CoreWLAN
import DiveCore

/// Carries out spoken commands on this Mac.
@MainActor
final class CommandRunner {
    let apps = Apps(), numbers: Numbers
    private let runner: Runner
    /// In pixels a second, while it keeps scrolling.
    private var speed = 600.0

    init(runner: Runner? = nil, numbers: Numbers? = nil) { (self.runner, self.numbers) = (runner ?? Runner(), numbers ?? Numbers()) }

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
        case .scroll(let direction, let distance):
            let isNumbered = numbers.isShown, request = numbers.request
            numbers.hide()
            try await scroll(direction, distance, ticket)
            // The one they are looking for was further down.
            if isNumbered {
                try await Task.sleep(for: .milliseconds(150))
                // Nothing may be called that down there.
                try? await number(request, ticket)
            }
        case .keepScrolling(let direction, let isSlow): try await keepScrolling(direction, isSlow, ticket)
        case .open(let name): try await apps.open(name)
        case .lastApp: try await apps.openLast()
        case .window(let place): try await Windows.put(place)
        case .showNumbers: try await number(nil, ticket)
        case .number(let request): try await number(request, ticket)
        case .hideNumbers: numbers.hide()
        case .pick(let number, let button, let count):
            guard let tag = numbers.tag(number) else { throw ActionError.refused("There is no number \(number).") }
            // Also after a stop.
            defer { numbers.hide() }
            // What cannot be taken back is on show for a moment, for as long as it can still be stopped.
            if tag.isFinal, button == .left {
                numbers.pointOut(number)
                try await runner.hold(for: .milliseconds(600), ticket: ticket)
            }
            guard let place = await numbers.place(of: tag) else { throw ActionError.refused("Number \(number) is no longer there.") }
            // First, or the click could look as if it had done nothing.
            numbers.hide()
            try await runner.run([.click(at: place, button: button, count: count)], ticket: ticket, givingPointerBack: true)
        case .volume(let percent): setVolume("output volume \(percent)")
        case .mute: setVolume("output muted true")
        case .unmute: setVolume("output muted false")
        case .sleep: try Process.run(URL(filePath: "/usr/bin/pmset"), arguments: ["sleepnow"])
        case .wifi(let isOn):
            do { try CWWiFiClient.shared().interface()?.setPower(isOn) } catch { throw ActionError.refused("macOS did not switch the Wi-Fi. \(error.localizedDescription)") }
        case .dark(let isDark): try setDark(isDark)
        default: break
        }
    }

    private func number(_ request: String?, _ ticket: Gate.Ticket) async throws {
        try await numbers.show(for: request) { runner.isOpen(ticket) }
    }

    // MARK: Scrolling

    private func scroll(_ direction: Command.Direction, _ distance: Command.Distance,
                        _ ticket: Gate.Ticket) async throws {
        let window = frontWindow(of: NSWorkspace.shared.frontmostApplication?.processIdentifier)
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

    private func keepScrolling(_ direction: Command.Direction, _ isSlow: Bool, _ ticket: Gate.Ticket) async throws {
        // At the slow one somebody can read along.
        speed = isSlow ? 120 : 600
        try await runner.run(aim(at: frontWindow(of: NSWorkspace.shared.frontmostApplication?.processIdentifier)), ticket: ticket)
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

    /// What the switch in System Settings does. The way that is public would first ask the person to let this app control another one.
    private func setDark(_ isDark: Bool) throws {
        guard let set = dlsym(dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY), "SLSSetAppearanceThemeLegacy") else {
            throw ActionError.refused("This macOS has no such switch any more.")
        }
        unsafeBitCast(set, to: (@convention(c) (Bool) -> Void).self)(isDark)
    }

    private func setVolume(_ setting: String) {
        NSAppleScript(source: "set volume \(setting)")?.executeAndReturnError(nil)
    }
}
