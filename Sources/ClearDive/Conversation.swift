import AppKit
import DiveCore

/// Joins hearing, doing and the notch: what the person says is carried out, and the notch shows it.
@MainActor
final class Conversation {
    private let notch: NotchModel
    private let setup: SetupGuide
    private let listener = Listener()
    private let commands = CommandRunner()
    private var sentence = SentenceReader()
    private var check: VoiceCheck?
    private var isOpen = false
    /// Counts the commands, so that the end of an older one is not shown over a newer one.
    private var latest = 0
    private var fading: Task<Void, Error>?

    init(notch: NotchModel, setup: SetupGuide) {
        self.notch = notch
        self.setup = setup
        Task { for await event in listener.events { take(event) } }
        // This takes a while, so it does not wait for the first click.
        Task { await listener.load() }
    }

    /// Opens the microphone, or closes it.
    func toggle() { isOpen ? close() : open() }

    /// Lets the person read commands aloud. They are only heard, not carried out.
    func checkVoice() {
        close()
        do {
            check = try VoiceCheck(apps: commands.apps)
            open()
        } catch {
            show(.trouble(error.localizedDescription), for: .seconds(6))
        }
    }

    private func open() {
        guard Permissions.here().allowed.isSuperset(of: [.control, .microphone]) else { return setup.open() }
        isOpen = true
        commands.apps.refresh()
        show(.loading(1))
        Task { [check] in await listener.start(tape: check?.tape.add) }
    }

    func close() { close(showing: .asleep) }

    private func close(showing last: NotchState) {
        isOpen = false
        check = nil
        commands.stop()
        show(last, for: last == .asleep ? nil : .seconds(6))
        Task { await listener.stop() }
    }

    private func take(_ event: ListenerEvent) {
        guard isOpen else { return }
        switch event {
        case .loading(let part): show(.loading(part))
        case .open: show(resting)
        case .hearing(let words):
            if let check { show(check.state(heard: words)) } else { hear(words, isOver: false) }
        case .said(let words):
            if let check { hear(words, in: check) } else { hear(words, isOver: true) }
        case .quiet: close()
        case .failed(let reason): close(showing: .trouble(reason))
        }
    }

    private func hear(_ words: String, in check: VoiceCheck) {
        do {
            let isRight = try check.hear(words)
            guard !check.isOver else { return close(showing: check.state()) }
            show(isRight ? .did(words) : .missed(words), for: .seconds(0.7))
        } catch {
            close(showing: .trouble(error.localizedDescription))
        }
    }

    private func hear(_ words: String, isOver: Bool) {
        switch sentence.hear(words, isOver: isOver, isApp: commands.apps.has) {
        case .command(let command): carryOut(command)
        case .unsure: show(.listening(words))
        case .unknown: show(.missed(words), for: .seconds(2))
        case .done: break
        }
    }

    private func carryOut(_ command: Command) {
        latest += 1
        let mine = latest
        let done = NotchState.did(commands.summary(of: command))
        show(done)
        Task {
            var end = done
            do {
                try await commands.run(command)
            } catch ActionError.stopped {
                end = .did(Command.stop.summary)
            } catch {
                end = .trouble(error.localizedDescription)
            }
            if mine == latest, isOpen { show(end, for: .seconds(1.5)) }
        }
    }

    /// What the notch shows while nothing is going on.
    private var resting: NotchState { isOpen ? check?.state() ?? .listening("") : .asleep }

    /// With a time, the state then makes room again, unless something newer is on show.
    private func show(_ state: NotchState, for time: Duration? = nil) {
        fading?.cancel()
        // The setup card stays until the person is done with it.
        guard notch.state != .setup else { return }
        notch.state = state
        guard let time else { return }
        fading = Task {
            try await Task.sleep(for: time)
            show(resting)
        }
    }
}
