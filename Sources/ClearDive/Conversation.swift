import AppKit
import DiveCore

/// Joins hearing, doing and the notch: what the person says is carried out, and the notch shows it.
@MainActor
final class Conversation {
    private let notch: NotchModel
    private let setup: SetupGuide
    private let listener = Listener()
    private let second = SecondOpinion()
    private let commands = CommandRunner()
    private var sentence = SentenceReader()
    private var check: VoiceCheck?
    private var isOpen = false
    /// Counts the finished sentences, so that an answer that comes late does not act after a newer one.
    private var sentences = 0
    /// Counts the commands, so that the end of an older one is not shown over a newer one.
    private var latest = 0
    private var fading: Task<Void, Error>?

    init(notch: NotchModel, setup: SetupGuide) {
        self.notch = notch
        self.setup = setup
        notch.level = { [meter = listener.meter] in meter.level(at: $0) }
        Task { for await event in listener.events { take(event) } }
        // This takes a while, so it does not wait for the first click.
        Task {
            await listener.load()
            await second.prepare(hints: hints)
        }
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
        Task { [check] in
            await second.prepare(hints: hints)
            await listener.start(tape: check?.tape.add)
        }
    }

    private var hints: [String] { ReadAloud.commands.map(\.say) + commands.apps.all }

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
            if let check { show(check.state(heard: words)) } else { hear(words) }
        case .said(let words, let sound):
            sentences += 1
            if let check { hear(words, sound, in: check) } else { hear(words, sound) }
        case .quiet: close()
        case .failed(let reason): close(showing: .trouble(reason))
        }
    }

    private func hear(_ words: String, _ sound: [Float], in check: VoiceCheck) {
        Task {
            let (command, again) = await hearAgain(sound, first: CommandMatcher.match(words, isApp: commands.apps.has))
            guard self.check === check else { return }
            do {
                let isRight = try check.hear(words, again: again, command: command)
                guard !check.isOver else { return close(showing: check.state()) }
                show(isRight ? .did(words) : .missed(words), for: .seconds(0.7))
            } catch {
                close(showing: .trouble(error.localizedDescription))
            }
        }
    }

    /// The sound comes with a finished sentence.
    private func hear(_ words: String, _ sound: [Float]? = nil) {
        switch sentence.hear(words, isOver: sound != nil, isApp: commands.apps.has) {
        case .command(let command) where !command.isOneLetter: carryOut(command)
        case .command(let command): makeSure(words, sound ?? [], first: command)
        case .unknown: makeSure(words, sound ?? [], first: nil)
        case .unsure: show(.listening)
        case .done: break
        }
    }

    private func makeSure(_ words: String, _ sound: [Float], first: Command?) {
        let mine = sentences
        show(.listening)
        Task {
            let command = await hearAgain(sound, first: first).command
            guard mine == sentences, isOpen else { return }
            if let command { carryOut(command) } else { show(.missed(words), for: .seconds(2)) }
        }
    }

    private func hearAgain(_ sound: [Float], first: Command?) async -> (command: Command?, again: String?) {
        // No command takes ten seconds to say.
        guard sound.count < 10 * SpeechTurns.sampleRate, let again = await second.text(of: sound) else { return (first, nil) }
        return (.agreed(first, CommandMatcher.match(again, isApp: commands.apps.has)), again)
    }

    private func carryOut(_ command: Command) {
        latest += 1
        let mine = latest
        let done = command == .stop ? NotchState.stopped : .did(commands.summary(of: command))
        show(done)
        Task {
            var end = done
            do {
                try await commands.run(command)
            } catch ActionError.stopped {
                end = .stopped
            } catch {
                end = .trouble(error.localizedDescription)
            }
            if mine == latest, isOpen { show(end, for: .seconds(1.5)) }
        }
    }

    /// What the notch shows while nothing is going on.
    private var resting: NotchState { isOpen ? check?.state() ?? .listening : .asleep }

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
