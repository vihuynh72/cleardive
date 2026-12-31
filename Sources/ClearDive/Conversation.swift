import AppKit
import DiveCore

/// Joins hearing, doing and the notch: what the person says is carried out, and the notch shows it.
@MainActor
final class Conversation {
    private let notch: NotchModel
    private let setup: SetupGuide
    private lazy var listener = Listener { [weak self] in await self?.isOver($0, $1) ?? false }
    private let second = SecondOpinion()
    private let commands = CommandRunner()
    private var sentence = SentenceReader()
    private var check: VoiceCheck?
    private var isOpen = false
    /// What the words so far mean, worked out at the last pause.
    private var meaning: Meaning?
    /// Counts the finished sentences, so that an answer that comes late does not act after a newer one.
    private var sentences = 0
    /// Counts the commands, so that the end of an older one is not shown over a newer one.
    private var latest = 0
    private var fading: Task<Void, Error>?
    private var unloading: Task<Void, Never>?

    init(notch: NotchModel, setup: SetupGuide) {
        self.notch = notch
        self.setup = setup
        notch.level = { [meter = listener.meter] in meter.level(at: $0) }
        Task { for await event in listener.events { take(event) } }
        // This takes a while, so it does not wait for the first click.
        Task {
            await listener.load()
            await second.prepare(hints: hints)
            if !isOpen { restLater() }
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
        unloading?.cancel()
        commands.apps.refresh()
        show(.loading(1))
        Task { [check] in
            await second.prepare(hints: hints)
            await listener.start(tape: check?.tape.add)
        }
        // The first time ever, macOS prepares the models for this Mac, which can take most of a minute.
        Task {
            try? await Task.sleep(for: .seconds(1))
            if isOpen, notch.state == .loading(1) { show(.loading(0.99)) }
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
        restLater()
    }

    /// The models take more than a gigabyte, so they do not stay when nobody talks for a while.
    private func restLater() {
        unloading?.cancel()
        unloading = Task {
            try? await Task.sleep(for: .seconds(300))
            if !Task.isCancelled, !isOpen { await listener.rest() }
        }
    }

    private func take(_ event: ListenerEvent) {
        guard isOpen else { return }
        switch event {
        case .loading(let part): show(.loading(part))
        case .open: show(resting)
        case .hearing(let words):
            if let check { return show(check.state(heard: words)) }
            if case .command(let command) = sentence.hear(words, isOver: false, isApp: commands.apps.has) { carryOut(command) }
        case .goesOn:
            // What was said before it comes again with the rest, so an answer to it that is still on its way is too late.
            sentences += 1
            sentence.goOn()
        case .said(let heard, let sound, _):
            sentences += 1
            let mine = sentences, known = meaning
            meaning = nil
            Task {
                let meaning = if let known, known.heard == heard { known } else { await understand(heard, sound) }
                if mine == sentences, isOpen { hear(meaning) }
            }
        case .quiet: close()
        case .failed(let reason): close(showing: .trouble(reason))
        }
    }

    // MARK: Understanding

    /// What was heard, and the command that it means.
    private struct Meaning {
        let heard: Heard
        let command: Command?
    }

    private func understand(_ heard: Heard, _ sound: [Float]) async -> Meaning {
        func match(_ text: String) -> Command? { CommandMatcher.match(text, isApp: commands.apps.has) }
        let one = match(heard.text), two = match(heard.other)
        guard one == nil, two == nil, asksForAnApp(heard.text), let third = await second.text(of: sound),
              SentenceReader.areAlike(heard.text, third) else { return Meaning(heard: heard, command: .agreed(one, two)) }
        return Meaning(heard: heard, command: match(third))
    }

    /// Unusual names are the one thing that Apple's recognizer is better at, because it can be told which ones there are.
    private func asksForAnApp(_ text: String) -> Bool {
        let text = text.lowercased()
        return ["open ", "launch ", "start ", "switch to ", "go to "].contains(where: text.hasPrefix) && text.split(separator: " ").count <= 5
    }

    /// Whether the person is done at this pause. A known command is complete, and anything else gets more time.
    private func isOver(_ heard: Heard, _ sound: [Float]) async -> Bool {
        if sentence.isDone { return true }
        let meaning = await understand(heard, sound)
        self.meaning = meaning
        return meaning.command != nil
    }

    private func hear(_ meaning: Meaning) {
        if let check { return hear(meaning, in: check) }
        guard sentence.hear(meaning.heard.text, isOver: true, isApp: commands.apps.has) != .done else { return }
        if let command = meaning.command { carryOut(command) } else { show(.missed(meaning.heard.text), for: .seconds(2)) }
    }

    private func hear(_ meaning: Meaning, in check: VoiceCheck) {
        do {
            let isRight = try check.hear(meaning.heard.text, again: meaning.heard.other, command: meaning.command)
            guard !check.isOver else { return close(showing: check.state()) }
            show(isRight ? .did(meaning.heard.text) : .missed(meaning.heard.text), for: .seconds(0.7))
        } catch {
            close(showing: .trouble(error.localizedDescription))
        }
    }

    // MARK: Doing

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
