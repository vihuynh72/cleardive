import AppKit
import Combine
import DiveCore

/// Joins hearing, doing and the notch: what the person says is carried out, and the notch shows it.
@MainActor
final class Conversation {
    /// What it works with. Tests bring their own, so that they never touch the person's Mac.
    struct Parts {
        var hearing = Listener.Parts()
        var second: SecondOpinion? = SecondOpinion()
        var runner: @MainActor (_ onEscape: @escaping @MainActor @Sendable () -> Void) -> Runner = { Runner(onEscape: $0) }
        /// Nil for the real Mac.
        var desk: (@MainActor (Runner) -> any WorkingDesk)?
        var isAllowed: @MainActor () -> Bool = { Permissions.here().allowed.isSuperset(of: [.control, .microphone]) }
        var log = WorkLog()
        var vocabulary = Words(), about = AboutMe(), recall: Recall? = Recall()
        /// Whether "Clear Dive" opens the microphone, and whether a film or music goes on that could be heard as a request.
        var wakes: @MainActor () -> Bool = { UserDefaults.standard.bool(forKey: Listener.setting) }
        var isLoud: @MainActor () -> Bool = { InputDevice.isDrownedOut }
        /// How many seconds without a word close the microphone. Nil when only the person does that.
        var patience: @MainActor () -> Int? = { Listener.patience() }
        /// The same while it waits for an answer. The person may have to look it up, and without it the work is given up.
        var patienceForAnAnswer = 1800
        /// How long the question stays what they are working on, and how long the answer can be put right.
        var patienceForAGoal = Duration.seconds(8), patienceForACorrection = Duration.seconds(3)
        var staysOn: @MainActor () -> Void = { UserDefaults.standard.set(0, forKey: Listener.length) }
        /// How often it looks whether a call is over.
        var pace = Duration.seconds(2)
        /// Whether the person is in a call, or records something.
        var isInACall: @MainActor () -> Bool = { InputDevice.isUsedElsewhere }
        var mouth: @MainActor () -> any Speaking = { Mouth.own }
        /// Where other apps say what goes on, whether the app is there that somebody can dictate into, and how long they do that at most.
        var center: NotificationCenter = DistributedNotificationCenter.default()
        var isDictationThere: @MainActor () -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: Listener.dictation).isEmpty }
        var longestDictation = Duration.seconds(900)
        /// Why nobody can be heard now. Nil when somebody can.
        var deafness: @MainActor () -> String? = { InputDevice.deafness }
        /// Whether somebody who has called from afar wants to hear the answers.
        var answersAloud: @MainActor () -> Bool = { Mouth.isWanted }
        /// The field that has the keyboard, and who carries out what somebody corrects while they dictate.
        var place: any TextPlace = ControlReader()
        var corrected: @MainActor (String) async -> String = { [proofreader = Proofreader()] in await proofreader.corrected($0) }
        var focus = FocusWatch.Parts()
        /// Whether the mouse was moved a moment ago. After a click on the notch the pointer often just stays there.
        var isMouseInUse: @MainActor () -> Bool = { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved) < 20 }
        /// Whether something happens for one of the first five times, so that the notch says more about it.
        var isNew: @MainActor (_ what: String) -> Bool = { what in
            let count = UserDefaults.standard.integer(forKey: what)
            if count < 5 { UserDefaults.standard.set(count + 1, forKey: what) }
            return count < 5
        }
    }

    private let parts: Parts
    private let notch: NotchModel
    private let setup: SetupGuide
    private lazy var listener = Listener(parts: parts.hearing, isUnderway: { [weak self] in self?.isUnderway ?? false }) { [weak self] in
        await self?.isOver($0, $1, isMore: $2) ?? false
    }
    private let commands: CommandRunner, runner: Runner
    private let engines: Engines
    private let jobs: Jobs
    private var assistant: Assistant!
    private let recordings = Recordings()
    /// It waits while somebody has asked for what is on the screen, has the notch in hand, or speaks. What a film says does not count.
    private(set) lazy var focus = FocusWatch(parts.focus, isBusy: { [weak self] in
        self.map { $0.isLocked || $0.isTyping || $0.running > 0 || $0.assistant.isWorking || $0.scribe != nil || $0.isElsewhere || $0.parts.isInACall() || $0.isMidSentence && !$0.parts.isLoud() } ?? true
    }, mayAsk: { [engines] in engines.chosen.kind == .claudePlan }, pause: { [commands] in Task { try? await commands.run(.playPause) } }, tell: { [weak self] in self?.show(.did($0)) })
    /// Waits for what they are working on. Once that is known, only a correction counts.
    private var question: Task<Void, Error>?, isSettled = false, closesAfterQuestion = false
    private var sentence = SentenceReader()
    private var check: VoiceCheck?
    private var isOpen = false
    /// Whether sound has arrived since the last click.
    private var isHearing = false
    /// How to begin, until something was said.
    private var hint = ("", "")
    /// Whether the last session began with "Clear Dive", and whether the screen is locked.
    private var isWoken = false, isLocked = false
    /// Whether a call was going on already when the microphone was opened.
    private var wasInACall = false
    /// What was said aloud last.
    private var spoken = ""
    private var isMidSentence = false
    /// Nothing covers the field while the person types.
    private var isTyping = false
    /// What is done with the typed text when it is no request.
    private var use: ((String) -> Void)?
    /// Whether nothing is an answer too.
    private var takesNothing = false
    /// Whether something has been made of the last sentence, and not only heard.
    private var isAnswered = true
    /// Types what is said, as long as the person dictates.
    private var scribe: Scribe?
    /// How to end that, how long the last dictated sentence was, and how often in a row nobody has said a word for 30 seconds.
    private var way = "", dictated = 0, pauses = 0
    /// What was dictated while the AI was at work.
    private var held: [String] = []
    /// The sentence that is being said has stopped the AI already, so it must not end the dictation too.
    private var hasStoppedTheAI = false
    /// The AI has brought the caret to where they want to dictate.
    private var dictatesNext = false
    /// A request that is over, because many things have the name that it calls.
    private var several: String?
    /// What a line of the app's menu does that is called like this, while the menu is open, and how it opens.
    /// The second one says whether the name may be misheard.
    var menuLine: (String, Bool) -> (@MainActor () -> Void)? = { _, _ in nil }
    var openMenu = {}
    /// How many commands are going on.
    private var running = 0
    /// What the words so far mean, worked out at the last pause.
    private var meaning: Meaning?
    /// Counts the finished sentences, so that an answer that comes late does not act after a newer one.
    private var sentences = 0
    /// Counts the commands, so that the end of an older one is not shown over a newer one.
    private var latest = 0
    /// What is still to be said aloud, and who is at it. Until they are through, nobody else is heard.
    private var script: [String] = []
    private(set) var talking: Task<Void, Never>?
    private var fading: Task<Void, Error>?
    /// Jobs that have ended while nobody looked, and how many went on at the last look.
    private var unseen: [JobRunner] = [], going = 0
    private var unloading: Task<Void, Never>?
    private var pointer: AnyCancellable?, locks: AnyCancellable?, work: AnyCancellable?, others: AnyCancellable?
    /// Waits for the person to come back from another app.
    private var returning: Task<Void, Error>?
    /// Opens the microphone again that the person has left on, and whether that takes "Clear Dive" now.
    private var reopening: Task<Void, Error>?, waitsForItsName = false
    /// The next step of the work would take away what was told too soon to read it.
    private var readsUntil = Date.distantPast

    init(notch: NotchModel, setup: SetupGuide, engines: Engines, jobs: Jobs, parts: Parts = Parts()) {
        self.parts = parts
        self.notch = notch
        self.setup = setup
        (self.engines, self.jobs) = (engines, jobs)
        let escape = Relay()
        runner = parts.runner { escape.act() }
        commands = CommandRunner(runner: runner)
        let mac = MacDesk(runner: runner, apps: commands.apps, notch: notch)
        mac.work = { [weak self] in
            try jobs.work(on: $0, $1)
            self?.advise()
        }
        mac.recite = { [weak self] in try self?.recite($0) }
        assistant = Assistant(desk: parts.desk?(runner) ?? mac, log: parts.log, vocabulary: parts.vocabulary,
                              names: { [apps = commands.apps] in apps.all },
                              work: { jobs.runners.suffix(5).map(\.brief) },
                              status: { [apps = commands.apps] in
                                  let callers = InputDevice.usersElsewhere
                                  return Power.status + (engines.maySeeScreen ? ". Open apps: \(apps.open.joined(separator: ", "))" : "")
                                      + (callers.isEmpty ? "" : ". \(callers.formatted()) \(callers.count == 1 ? "uses" : "use") the microphone, so they may be in a call: mute, camera and leave mean the call then")
                              },
                              model: { engines.chosen.name }, tip: { [weak self] in self?.tip ?? "" }, source: {
            mac.showsScreen = engines.maySeeScreen
            return engines.source
        }, adviser: { engines.makeAdviser() }, team: { Team.standingBy(engines) }, finder: { engines.makeFinder() }, agenda: { engines.makeAgenda() }, about: parts.about,
        recall: parts.recall, mayKnow: { engines.maySeeScreen }) { [weak self] in
            if let self, .now < readsUntil, $0.isUnderway { return }
            self?.show($0)
            self?.speak($0)
        }
        assistant.onDictate = { [weak self] in self?.dictatesNext = true }
        assistant.onSeveral = { [weak self] in self?.several = $0 }
        assistant.isDictating = { [weak self] in self?.scribe != nil }
        assistant.onEnd = { [weak self] in
            // Now there is something to read.
            self?.pauses = 0
            self?.hush()
            // It may have clicked somewhere else.
            self?.scribe?.forget()
            self?.typeWhatWaited()
            if self?.dictatesNext == true { self?.dictate() }
            if let request = self?.several { self?.carryOut(.number(request)) }
            self?.several = nil
        }
        escape.act = { [weak self] in
            guard let self else { return }
            silence()
            commands.numbers.hide()
            take(typed: nil)
            if assistant.isWorking { return carryOut(.stop) }
            assistant.stop()
            endDictation()
        }
        notch.level = { [meter = listener.meter] in meter.level(at: $0) }
        notch.onAnswer = { [weak self] in self?.answer($0) }
        Task { for await event in listener.events { take(event) } }
        setup.onOpen = { [weak self] in self?.close() }
        setup.onReady = { [weak self] in self?.open(with: ("It is ready. Try it", "Say “open Safari”")) }
        jobs.onEnd = { [weak self] in self?.announce($0) }
        engines.spending.onNear.withLock { $0 = { text in Task { @MainActor [weak self] in self?.tell(text, for: 4) } } }
        work = jobs.changes.sink { [weak self] in self?.showJobs() }
        getReady()
        // Whoever moves the pointer onto the notch is about to click it.
        pointer = notch.$state.filter { $0 == .peek }.sink { [weak self] _ in self?.getReady() }
        let center = parts.center
        others = center.publisher(for: Listener.elsewhere).compactMap { ["begin": true, "end": false][$0.object as? String] }
            .receive(on: DispatchQueue.main).sink { [weak self] in self?.leave($0) }
        locks = center.publisher(for: .init("com.apple.screenIsLocked")).map { _ in true }
            .merge(with: center.publisher(for: .init("com.apple.screenIsUnlocked")).map { _ in false })
            .receive(on: DispatchQueue.main).sink { [weak self] in self?.lock($0) }
        doze()
        stayOn()
    }

    /// For somebody who wants it always on: it opens by itself, as soon as nobody is in a call and the screen is not locked.
    func stayOn() {
        reopening?.cancel()
        guard parts.patience() == nil, !isOpen else { return }
        reopening = Task {
            while isLocked || isTyping || setup.isUnderway || !parts.isAllowed() || parts.deafness() != nil || parts.isInACall() {
                try await Task.sleep(for: parts.pace)
            }
            try Task.checkCancellation()
            if !isOpen { open() }
        }
    }

    /// Nobody is there to say anything, and the room may hold others.
    private func lock(_ isLocked: Bool) {
        self.isLocked = isLocked
        if isLocked { silence() }
        let wasOpen = isOpen
        isOpen ? close() : doze()
        if wasOpen { stayOn() }
        // Whoever comes back may ask what is next.
        if !isLocked { readAgenda() }
    }

    /// Whether the person talks to another app now.
    var isElsewhere: Bool { listener.isElsewhere.withLock { $0 } }

    /// The other app says itself when somebody dictates into it. It may have gone before it says that this is over, and anybody can
    /// pretend to be it, so nothing else may ever come of that.
    private func leave(_ isLeaving: Bool) {
        let isElsewhere = isLeaving && parts.isDictationThere()
        returning?.cancel()
        listener.isElsewhere.withLock { $0 = isElsewhere }
        guard isElsewhere else { return }
        returning = Task {
            let end = ContinuousClock.now + parts.longestDictation
            while .now < end, parts.isDictationThere() { try await Task.sleep(for: .seconds(1)) }
            listener.isElsewhere.withLock { $0 = false }
        }
    }

    private func readAgenda() { Task { [agenda = engines.makeAgenda()] in await agenda?.refresh() } }

    /// While nothing goes on it waits for "Clear Dive", if the person wants that, and otherwise the microphone is off.
    func doze() {
        guard !isOpen else { return }
        let waits = (parts.wakes() || waitsForItsName) && !isLocked && parts.isAllowed()
        if waits, parts.answersAloud() { parts.mouth().fetch() }
        Task { waits ? await listener.doze() : await listener.stop() }
    }

    /// While a film goes on, whatever it says could pass for a request, and in a call the person talks to others. So the microphone
    /// closes after each request then, and the next one begins with "Clear Dive", or with a click.
    /// The same after three sentences in a row that were not meant for it: somebody is there, but they talk to somebody else.
    private func hush() {
        guard isOpen, scribe == nil, question == nil, !assistant.isWorking, running == 0 else { return }
        let isInACall = parts.isInACall()
        guard assistant.ignored >= 3 || isInACall || isWoken && parts.isLoud() else { return }
        waitsForItsName = parts.patience() == nil && !isInACall
        stopListening()
        if isInACall { stayOn() }
        if case .listening = notch.state { show(waitsForItsName ? .did("Say “Clear Dive” when you need me") : resting) }
    }

    /// Whoever has called from afar does not see the notch. So they hear a question, what went wrong, and the answer when they
    /// wanted to know something. That something is done, they can see or do not need to know.
    private func speak(_ state: NotchState) {
        let text: String? = switch state {
        case .did(let text, _, _) where CommandMatcher.isQuestion(assistant.said.last ?? ""): text
        case .asking(let question, let answers, nil): answers.isEmpty ? question : "\(question) \(answers.formatted(.list(type: .or)))?"
        case .trouble(let reason, _): reason
        default: nil
        }
        if let text { say(text) }
    }

    private func say(_ answer: String) {
        guard isWoken, answer != spoken, parts.answersAloud(), !parts.isInACall(), !isElsewhere else { return }
        spoken = answer
        silence()
        talk(answer)
    }

    /// Reads something to somebody who has asked for that, from wherever they did. One text follows the other.
    func recite(_ text: String) throws {
        guard !parts.isInACall(), !isElsewhere else { throw DeskError.refused("They are in a call, or they dictate, and it would be heard there. Put it into done instead, as short as it can be.") }
        guard parts.mouth().isThere else {
            parts.mouth().fetch()
            throw DeskError.refused("The voice is being downloaded just now. Say in done that they can ask again in two minutes.")
        }
        talk(text)
    }

    /// While it talks nobody else is heard, but for a "stop".
    private func talk(_ text: String) {
        script += text.split(separator: "\n").map { SpokenText.of(String($0)) }
        guard talking == nil else { return }
        talking = Task {
            listener.isDeaf.withLock { $0 = true }
            repeat {
                while !script.isEmpty {
                    let text = script.removeFirst()
                    var ear: Task<Void, Never>?
                    await parts.mouth().say(text) { own in
                        ear = Task { if await listener.hearsStop(during: text, own: own) { carryOut(.stop) } }
                    }
                    ear?.cancel()
                }
                // The room takes a moment too.
                try? await Task.sleep(for: .milliseconds(250))
            } while !script.isEmpty
            listener.isDeaf.withLock { $0 = false }
            talking = nil
        }
    }

    private func silence() {
        script = []
        parts.mouth().hush()
    }

    /// Somebody has called. What they want comes in the same breath or in the next.
    private func wake() {
        // They have the keyboard, or the setup needs the notch.
        guard !isOpen, !isTyping, !setup.isUnderway, notch.state != .setup else { return doze() }
        begin()
        (isHearing, isWoken, spoken) = (true, true, "")
        parts.mouth().getReady()
        show(resting)
    }

    /// Loads what takes a moment, so that a click finds it ready.
    private func getReady() {
        Task { await parts.second?.prepare(hints: hints) }
        Task(priority: .utility) { await parts.recall?.refresh() }
        readAgenda()
        Task {
            await listener.load()
            if !isOpen { restLater() }
        }
    }

    /// Stops the AI. When it is not at work, opens the microphone or closes it.
    func toggle() {
        if isTyping { return take(typed: nil) }
        if assistant.isWorking { return carryOut(.stop) }
        if talking != nil { return silence() }
        if question != nil { return endQuestion() }
        // While it says what went wrong it looks closed, so a click means: listen again.
        if isOpen, case .trouble = notch.state { return show(resting) }
        if !isOpen, parts.isAllowed(), !setup.isUnderway, let why = parts.deafness() { return askForWords(why: "\(why), so type it") }
        isOpen ? close() : open()
    }

    /// Lets the person type a request instead of saying it, or closes the field again.
    func type() {
        if isTyping { return take(typed: nil) }
        guard parts.isAllowed() else { return setup.open() }
        endDictation()
        if question != nil {
            let goesOn = !closesAfterQuestion
            ask(for: "What are you working on?", orNothing: true) { [weak self] in
                guard let self else { return }
                if let command = match($0) { carryOut(command) } else if !takeGoal($0) { ask(Heard(text: $0, other: "")) }
            }
            return goesOn ? stayOn() : ()
        }
        // The microphone would hear the keys. The work goes on, because what is typed can be meant for it.
        if isOpen { assistant.isWorking ? stopListening() : close() }
        commands.apps.refresh()
        assistant.getReady()
        if case .asking(let question, let answers, _) = assistant.state { askForWords(question, answers) } else { askForWords() }
    }

    private func askForWords(_ question: String = "", _ answers: [String] = [], why: String = "", for use: NotchState.Typed = .request) {
        fading?.cancel()
        isTyping = true
        notch.state = .typing(question, answers: answers, why: why, for: use)
    }

    /// Asks for something that is no request. When it cannot be used, it says why and asks again.
    func ask(for thing: String, _ answers: [String] = [], why: String = "", isSecret: Bool = false, orNothing: Bool = false, _ use: @escaping (String) throws -> Void) {
        if isOpen { close() }
        askForWords(thing, answers, why: why, for: isSecret ? .secret : .thing)
        takesNothing = orNothing
        self.use = { [weak self] text in
            self?.notch.state = self?.resting ?? .asleep
            do { try use(text) } catch { self?.ask(for: thing, answers, why: error.localizedDescription, isSecret: isSecret, use) }
        }
    }

    // MARK: Focus

    private static let promise = NotchState.did("Focus is on", proof: "I'll bring you back from YouTube, Instagram and the like")

    /// For the line in the menu.
    func switchFocus() { carryOut(focus.isOn ? .stopFocus : .focus("")) }

    private func focus(on task: String) {
        guard parts.isAllowed(), !setup.isUnderway else { return setup.open() }
        if !focus.isOn { focus.start() }
        // "Just focus" is an answer too.
        if !task.isEmpty || question != nil { return _ = takeGoal(task) }
        if focus.hasGoal { return tell(focus.words) }
        guard parts.deafness() == nil, !parts.isInACall(), !isElsewhere else { return show(Self.promise) }
        guard parts.isLoud() else { return askForGoal() }
        // Nobody can be heard over the film that they want to get away from.
        show(Self.promise)
        Task { if await !focus.isAtPlay, focus.isOn, !focus.hasGoal { askForGoal() } }
    }

    private func askForGoal() {
        (isSettled, closesAfterQuestion) = (false, !isOpen)
        waitForGoal(parts.patienceForAGoal)
        isOpen ? show(resting) : open()
    }

    private func waitForGoal(_ time: Duration) {
        question?.cancel()
        question = Task {
            // A headset can need a while.
            for _ in 0..<500 where !isHearing { try await Task.sleep(for: .milliseconds(20)) }
            try await Task.sleep(for: time)
            while isMidSentence || !isAnswered { try await Task.sleep(for: .milliseconds(20)) }
            endQuestion()
        }
    }

    /// False for what is no goal but a request.
    private func takeGoal(_ said: String) -> Bool {
        switch said.isEmpty ? .nothing : Focus.answer(in: said) {
        case .request: return false
        case .unfinished: return true
        case .nothing: show(Self.promise)
        case .goal(let goal):
            focus.aim(at: goal)
            show(.did(focus.words))
        }
        if question != nil {
            isSettled = true
            waitForGoal(parts.patienceForACorrection)
        }
        return true
    }

    /// The microphone is again as it was before.
    private func endQuestion(says: Bool = true) {
        let wasOpenOnlyForIt = closesAfterQuestion && question != nil, isUnanswered = !isSettled
        question?.cancel()
        question = nil
        if wasOpenOnlyForIt { stopListening() }
        guard says, !assistant.isWorking else { return }
        if isUnanswered { show(Self.promise) } else if case .listening = notch.state { show(resting) }
    }

    /// A click on an answer counts like saying it.
    private func answer(_ words: String) {
        if use != nil { return take(typed: words) }
        isTyping = false
        assistant.hear(Heard(text: words, other: ""))
    }

    /// What was typed. Nil when the person has left without it.
    func take(typed text: String?) {
        guard isTyping else { return }
        let use = use
        (isTyping, self.use) = (false, nil)
        // A question that was left open stays on show, but without the field.
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty || use != nil && takesNothing else { return notch.state = resting }
        if let use { return use(text) }
        match(text).map(carryOut) ?? ask(Heard(text: text, other: ""))
    }

    /// Lets the person read commands aloud. They are only heard, not carried out.
    func checkVoice() {
        close()
        do {
            check = try VoiceCheck(apps: commands.apps)
            open()
        } catch {
            show(.trouble(error.localizedDescription))
        }
    }

    private func open(with hint: (String, String)? = nil) {
        guard parts.isAllowed(), !setup.isUnderway else { return setup.open() }
        if let why = parts.deafness() { return show(.trouble("\(why). Connect a headset, or choose a microphone in the menu under Voice")) }
        begin(with: hint)
        show(resting)
        // Whoever reads one command after the other aloud does not go on with the last one.
        Task { [joins = check == nil] in await listener.start(joins: joins) }
        // A headset can need a while.
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard isOpen, !isHearing, question == nil, case .listening = notch.state else { return }
            show(.listening("Almost ready", such: "The microphone is switching on", isReady: false))
        }
    }

    private func begin(with hint: (String, String)? = nil) {
        (isOpen, isWoken, wasInACall, assistant.ignored) = (true, false, parts.isInACall(), 0)
        (pauses, waitsForItsName) = (0, false)
        reopening?.cancel()
        unloading?.cancel()
        commands.apps.refresh()
        Task { await engines.refresh() }
        self.hint = hint ?? (check == nil && parts.isNew("listenings") ? ("Say what you want", "Such as “open the top story”") : ("", ""))
        getReady()
    }

    private var hints: [String] {
        ReadAloud.commands.map(\.say) + commands.apps.all + Site.all.map(\.name) + parts.vocabulary.all + engines.all.map { "Switch to \($0.name)" }
    }

    func close() { close(showing: .asleep) }

    private func close(showing last: NotchState) {
        silence()
        dictatesNext = false
        commands.numbers.hide()
        reopening?.cancel()
        waitsForItsName = false
        stopListening()
        assistant.stop()
        commands.stop()
        show(last)
        endDictation()
    }

    private func stopListening() {
        (isOpen, isHearing) = (false, false)
        check = nil
        question?.cancel()
        question = nil
        // The next session begins afresh, and what is still being worked out for this one comes too late.
        (sentence, isMidSentence, meaning, isAnswered) = (SentenceReader(), false, nil, true)
        sentences += 1
        doze()
        restLater()
    }

    /// The models take more than a gigabyte, so they do not stay when nobody talks for a while.
    private func restLater() {
        unloading?.cancel()
        unloading = Task {
            try? await Task.sleep(for: .seconds(300))
            guard !Task.isCancelled, !isOpen else { return }
            await listener.rest()
            parts.mouth().rest()
        }
    }

    private func take(_ event: ListenerEvent) {
        if event == .woken { return wake() }
        guard isOpen else { return }
        switch event {
        case .woken: break
        case .loading(1) where isHearing: show(resting)
        case .loading(let part): show(.loading(part))
        case .open:
            isHearing = true
            show(resting)
        case .hearing(let words):
            pauses = 0
            if let check { return show(check.state(heard: words)) }
            if dictates { return }
            if !isMidSentence {
                // A call has begun since the microphone was opened, so this is said to somebody else.
                if !wasInACall, !assistant.isWorking, parts.isInACall() {
                    close()
                    return stayOn()
                }
                assistant.getReady()
            }
            isMidSentence = true
            let holds = holdsText
            guard case .command(let command) = sentence.hear(words, isOver: false, isApp: commands.apps.has), !holds || command == .stop else { return }
            hasStoppedTheAI = holds
            carryOut(command)
        case .goesOn:
            // What was said before it comes again with the rest, so an answer to it that is still on its way is too late.
            sentences += 1
            sentence.goOn()
            assistant.hold()
        case .dropped:
            (sentence, isMidSentence, meaning, hasStoppedTheAI) = (SentenceReader(), false, nil, false)
            scribe?.dropDraft()
            // A model can have begun to think about the first half.
            if !assistant.isWorking { assistant.stop() }
        case .said where hasStoppedTheAI: (hasStoppedTheAI, isMidSentence, sentence) = (false, false, SentenceReader())
        case .said(let heard, let sound, let isMore) where holdsText && !heard.isCall && match(heard.text) != .stop:
            keep(sound, [heard.text], "dictated")
            if isMore, !held.isEmpty { held.removeLast() }
            held.append(heard.text)
        case .said(let heard, let sound, let isMore) where dictates && (!heard.isCall || Dictation.isOnlyAnOrder(heard.text)):
            dictated = sound.count
            keep(sound, [heard.text], "dictated")
            scribe?.hear(heard.text, isMore: isMore)
        case .said(let heard, let sound, let isMore):
            // What is dictated after it does not belong to it.
            dictated = .max
            scribe?.dropDraft()
            (isMidSentence, isAnswered, hint) = (false, false, ("", ""))
            sentences += 1
            let mine = sentences, known = meaning
            meaning = nil
            Task {
                let meaning = if let known, known.heard == heard { known } else { await understand(heard, sound) }
                guard mine == sentences, isOpen else { return }
                isAnswered = true
                hear(meaning, sound, isMore: isMore)
            }
        // Somebody may be reading. Whoever dictates may think for two minutes.
        case .quiet:
            if talking != nil { return }
            pauses += 1
            guard let patience = parts.patience(), pauses * 30 >= max(patience, assistant.isAsking ? parts.patienceForAnAnswer : dictates ? 120 : 0) else { return }
            if assistant.isAsking || !assistant.isWorking && running == 0 { close() }
        case .failed(let reason): close(showing: .trouble(reason))
        }
    }

    /// Whether the last sentence can still be changed by what follows it. A dictated one only while it is short, or somebody who
    /// goes on without a pause would have everything read again each time.
    private var isUnderway: Bool { dictates ? dictated < 12 * SpeechTurns.sampleRate : !isAnswered || assistant.isWorking }

    // MARK: Dictating

    /// Whether what is said is text. While the AI does something in between, it is meant for the AI.
    private var dictates: Bool { scribe != nil && !assistant.isWorking }

    /// Whoever dictates goes on while the AI does something for them, as in "Clear Dive, make that shorter". That is still text, and
    /// waits until the AI is done.
    private var holdsText: Bool { scribe != nil && assistant.isWorking && !assistant.isAsking }

    private func typeWhatWaited() {
        for text in held { scribe?.hear(text) }
        held = []
    }

    /// Types what is said from here on into the field that has the keyboard, beginning with what came in the same breath.
    func dictate(_ first: String = "") {
        dictatesNext = false
        if !isOpen { open() }
        guard isOpen, scribe == nil else { return }
        assistant.stop()
        let new = Scribe(runner: runner, names: { [words = parts.vocabulary] in words.alikes }, place: parts.place, corrected: parts.corrected)
        new.onChange = { [weak self] in self.map { $0.show($0.resting) } }
        new.onTrouble = { [weak self] in self?.show(.trouble($0)) }
        new.onName = { [weak self] name in
            self?.parts.vocabulary.learn(name)
            if self?.assistant.isWorking == false { self?.show(.did("I spell it \(name) from now on")) }
        }
        new.onEnd = { [weak self] wish in
            self?.show(.command("Done"))
            self?.endDictation()
            if !wish.isEmpty { self?.assistant.hear(Heard(text: wish, other: "")) }
        }
        listener.isDictating.withLock { $0 = true }
        // From now on their clicks and keys count, and Escape twice ends it.
        _ = runner.watch?.start()
        (scribe, way, pauses) = (new, parts.isNew("dictations") ? "Say “stop dictating” to end it" : "", 0)
        Task { _ = await parts.corrected("") }
        if !first.isEmpty { new.hear(first) }
        show(resting)
    }

    private func endDictation() {
        guard let old = scribe else { return }
        (scribe, held, hasStoppedTheAI) = (nil, [], false)
        listener.isDictating.withLock { $0 = false }
        old.stop()
    }

    /// A request, or the wish to dictate.
    private func ask(_ heard: Heard) {
        if !assistant.isWorking, scribe == nil, let first = Dictation.begun(by: heard.text) { return dictate(first) }
        commands.numbers.hide()
        assistant.hear(heard)
    }

    // MARK: Understanding

    /// What was heard, and what it means as far as that can be said without a model.
    private struct Meaning {
        let heard: Heard
        let command: Command?
    }

    private func match(_ text: String) -> Command? {
        if commands.numbers.isShown, let pick = CommandMatcher.pick(in: text) { return pick }
        if focus.isOn, Focus.asksForTheGoal(text) { return .focus("") }
        let command = CommandMatcher.match(text, isApp: commands.apps.has) { engines.named($0) != nil }
        // While the menu is open its lines come first, and short words alone are often misheard.
        if command != .stop, menuLine(text, command == nil) != nil { return .menu(text) }
        // In a call they mean their microphone, and only the AI finds the button for that.
        return [.mute, .unmute].contains(command) && parts.isInACall() ? nil : command
    }

    private func understand(_ heard: Heard, _ sound: [Float]) async -> Meaning {
        let one = match(heard.text), two = match(heard.other)
        guard one == nil, two == nil, asksForAnApp(heard.text), let third = await secondOpinion(on: sound),
              SentenceReader.areAlike(heard.text, third) else { return Meaning(heard: heard, command: .agreed(one, two)) }
        return Meaning(heard: heard, command: match(third))
    }

    /// Nobody is heard while this is awaited, not even a stop, and macOS may have to fetch its model first.
    private func secondOpinion(on sound: [Float]) async -> String? {
        await withTaskGroup(of: String?.self) { [second = parts.second] group in
            group.addTask { await second?.text(of: sound) }
            group.addTask { try? await Task.sleep(for: .milliseconds(700)); return nil }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    /// Unusual names are the one thing that Apple's recognizer is better at, because it can be told which ones there are.
    private func asksForAnApp(_ text: String) -> Bool {
        let text = CommandMatcher.request(in: text).lowercased()
        return ["open ", "launch ", "start ", "switch to ", "go to "].contains(where: text.hasPrefix) && text.split(separator: " ").count <= 5
    }

    /// Whether the person is done at this pause. A known command is complete. Anything else gets more time, and the model
    /// uses that time to think about what was said so far.
    private func isOver(_ heard: Heard, _ sound: [Float], isMore: Bool) async -> Bool {
        if sentence.isDone { return true }
        if dictates {
            // What cannot be taken back waits for the end of the sentence like any other.
            if heard.isCall ? Dictation.isOnlyAnOrder(heard.text) : Dictation.endsWithAnOrder(heard.text) { return !Dictation.endsForGood(heard.text) }
            if !heard.isCall { scribe?.hear(heard.text, isMore: isMore, isDraft: true) }
            return false
        }
        // What is dictated stays on this Mac, so no model may think ahead about it.
        if holdsText { return match(heard.text) == .stop }
        if let first = Dictation.begun(by: heard.text) { return first.isEmpty }
        let meaning = await understand(heard, sound)
        self.meaning = meaning
        guard meaning.command == nil, check == nil, question == nil, isOpen, !Self.isNothing(heard) else { return meaning.command != nil }
        assistant.guess(heard)
        return await assistant.isClear(heard.text)
    }

    /// Whether it is no more than an "okay" or a "hmm".
    private static func isNothing(_ heard: Heard) -> Bool { CommandMatcher.request(in: heard.text).isEmpty }

    private func hear(_ meaning: Meaning, _ sound: [Float], isMore: Bool) {
        let heard = meaning.heard
        if let check { return hear(meaning, sound, in: check) }
        let reading = sentence.hear(heard.text, isOver: true, isApp: commands.apps.has)
        // It must not interrupt the work, but it can be the answer to a question.
        let isNothing = Self.isNothing(heard) && !isMore && !assistant.isAsking && meaning.command == nil
        keep(sound, [heard.text, heard.other],
             reading == .done ? "done early" : isNothing ? "nothing" : meaning.command.map(commands.summary) ?? "asked the model")
        if reading == .done { return }
        if isNothing { return assistant.isWorking ? () : assistant.stop() }
        if question != nil, meaning.command == nil, !assistant.isWorking, !isSettled || Focus.corrects(heard.text), takeGoal(heard.text) { return }
        // "Scroll down a bit and open the second story": the first half is done.
        if case .rest(let words) = reading {
            return match(words).map(carryOut) ?? ask(Heard(text: words, other: ""))
        }
        // What became of its beginning is with the model by now, so the whole goes there too. And "top" or "down" can be
        // the answer to its question.
        if let command = meaning.command, !isMore, command == .stop || !assistant.isAsking {
            carryOut(command)
        } else {
            ask(heard)
        }
    }

    private func hear(_ meaning: Meaning, _ sound: [Float], in check: VoiceCheck) {
        do {
            let isRight = try check.hear(meaning.heard.text, again: meaning.heard.other, command: meaning.command, sound: sound)
            guard !check.isOver else { return close(showing: check.state()) }
            // The next one follows at once.
            show(isRight ? .did(meaning.heard.text) : .missed(meaning.heard.text), for: .milliseconds(700))
        } catch {
            close(showing: .trouble(error.localizedDescription))
        }
    }

    private func keep(_ sound: [Float], _ heard: [String], _ outcome: String) {
        guard recordings.isOn else { return }
        Task.detached(priority: .utility) { [recordings] in recordings.keep(sound, heard: heard, outcome: outcome) }
    }

    // MARK: Doing

    private func carryOut(_ command: Command) {
        // Whoever says it to the question means the focus.
        if command == .stop, question != nil, !isSettled, running == 0, !assistant.isWorking { return carryOut(.stopFocus) }
        // Without work this ends a guess at what turned out to be a command. And the AI could do nothing while it keeps
        // scrolling.
        let isInstead = switch command { case .stop, .keepScrolling: true; default: !assistant.isWorking }
        let time = assistant.elapsed
        if command == .stop {
            silence()
            if !assistant.isWorking { endDictation() }
        }
        if isInstead { assistant.stop() }
        assistant.ignored = 0
        // The AI cannot have brought the caret anywhere, if it was stopped on the way there.
        dictatesNext = false
        // The caret can be somewhere else after it, or another app in front.
        scribe?.forget()
        latest += 1
        switch command {
        case .model(let name): return switchModel(to: name)
        case .menu(let name):
            if name.isEmpty || menuLine(name, true) == nil { openMenu() }
            menuLine(name, true)?()
            // In a call the next sentence is for the others.
            return hush()
        // The work goes on, and nobody needs to listen for that.
        case .rest: return assistant.isWorking ? stopListening() : close()
        case .stayOn:
            parts.staysOn()
            return show(.did(command.summary))
        case .focus(let task): return focus(on: task)
        case .stopFocus:
            endQuestion(says: false)
            return show(.did(command.summary, proof: focus.stop() ?? ""))
        case .news: return tell(jobs.news)
        case .stopWork:
            tell(jobs.going.isEmpty ? jobs.news : command.summary)
            return jobs.stopAll()
        case .goOnWork:
            tell(jobs.resting.isEmpty ? jobs.news : command.summary)
            return jobs.goOnAll()
        default: break
        }
        // They stand where things were before.
        switch command {
        case .pick, .scroll, .number: break
        default: commands.numbers.hide()
        }
        let mine = latest, wasOpen = isOpen
        // Its word would close the title of the work for a moment, and what it does can be seen or heard anyway.
        if !assistant.isWorking { show(command == .stop ? .stopped(after: time) : .command(command.word)) }
        Task {
            running += 1
            defer { running -= 1 }
            do {
                try await commands.run(command)
                // Only now, because the stop would end this too.
                if command == .stop { typeWhatWaited() }
            } catch {
                // Unless it was closed meanwhile, or opened.
                guard mine == latest, isOpen == wasOpen else { return }
                show(error as? ActionError == .stopped ? .stopped() : .trouble(error.localizedDescription))
            }
        }
    }

    private func tell(_ text: String, for seconds: Double = 0) {
        readsUntil = .now + seconds
        show(.did(text))
        // Nobody is heard while it speaks, and then nobody could stop the AI.
        if !assistant.isWorking { say(text) }
    }

    /// Somebody who hands over a job is about to leave.
    private func advise() {
        guard let advice = Power.advice() else { return }
        Task {
            while assistant.isWorking { try? await Task.sleep(for: .milliseconds(200)) }
            try? await Task.sleep(for: .seconds(1.5))
            if !jobs.going.isEmpty { tell(advice) }
        }
    }

    /// News that nobody has asked for. They wait while something else is going on, and until somebody is there to read them.
    private func announce(_ job: JobRunner) {
        unseen.append(job)
        showJobs()
        Task {
            var isAway: Bool { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!) > 3 }
            while !notch.state.isResting || isAway { try? await Task.sleep(for: .milliseconds(500)) }
            show(job.result)
            unseen.removeAll { $0 === job }
            showJobs()
        }
    }

    /// Below the closed notch, and under the pointer.
    private func showJobs() {
        if jobs.going.count > going { assistant.handOver() }
        going = jobs.going.count
        let rows = (unseen + jobs.going).map(\.row)
        if rows != notch.jobs { notch.jobs = rows }
    }

    /// What is going on keeps its model. The next request gets the new one.
    private func switchModel(to name: String) {
        guard let engine = engines.named(name) else { return }
        do { try engines.choose(engine) } catch { return show(.trouble(error.localizedDescription)) }
        tell(Command.model(engine.name).summary)
    }

    /// Nothing else says how to end it. By voice only where somebody listens.
    private var tip: String { !parts.isNew("requests") ? "" : isOpen ? "Say “stop” to end it" : "Click to stop" }

    /// What the notch shows while nothing is going on.
    private var resting: NotchState {
        guard isOpen else { return assistant.state ?? .asleep }
        let hint = question != nil && !isSettled ? ("Focus is on", "What are you working on? Just say it") : hint
        guard isHearing else { return .listening(hint.0, such: hint.1, isReady: false) }
        if let state = check?.state() ?? assistant.state { return state }
        guard let scribe else { return .listening(hint.0, such: hint.1) }
        return .listening("Dictating", such: scribe.waits ? "Click where the text belongs" : way)
    }

    /// Some states make room again after a while, unless something newer is on show.
    private func show(_ state: NotchState, for time: Duration? = nil) {
        fading?.cancel()
        // The setup card stays until the person is done with it.
        guard notch.state != .setup, !isTyping else { return }
        // Nobody listens for the answer, so it has to be typed too.
        if case .asking(let question, let answers, nil) = state, !isOpen { return askForWords(question, answers) }
        if case .listening = state, !isOpen { return show(resting) }
        notch.state = state
        guard let stay = time ?? state.stay else { return }
        fading = Task {
            try await Task.sleep(for: stay)
            // Nobody takes away what is just being read, by them or to them.
            while time == nil, talking != nil || notch.isPointerOn && parts.isMouseInUse(), case .did = state { try await Task.sleep(for: .milliseconds(100)) }
            hush()
            show(resting)
        }
    }
}

extension JobRunner {
    /// What it is at, and how far it has come.
    var row: NotchCopy.Job {
        let job = record.job, isStuck = if case .stuck = job.state { true } else { false }
        let now = if let what = record.waitsFor { "waits for \(what)" }
            else if let end = record.pausedUntil { "pause until \(end.formatted(.dateTime.hour().minute()))" }
            else if job.state == .planning { job.checks.isEmpty ? "planning" : "a second look" }
            else if isOver { isStuck ? "stuck" : "over" }
            else { job.checks.first { !$0.passes && !$0.isGivenUp }?.claim ?? doing }
        return NotchCopy.Job(name: name, now: now, done: job.passing, all: job.checks.count, isStuck: isStuck)
    }

    /// How it has ended.
    var result: NotchState {
        let job = record.job, time = record.ended?.timeIntervalSince(record.began)
        let proof = job.checks.isEmpty ? "" : "\(job.passing) of \(job.checks.count) checks pass"
        if record.isIn == true { return .did("\(name) has it now", proof: record.note ?? "Nothing was pushed") }
        if let note = record.note { return .did("\(name) is done", proof: "\(proof). \(note)", took: time) }
        return switch job.state {
        case .stuck(let why): .trouble("\(name) is stuck. \(why)", after: time)
        case .stopped: .did("\(name) has stopped", proof: proof)
        default: .did("\(name) is done", proof: proof + (job.unchecked?.first.map { ". Not checked: \($0)" } ?? ""), took: time)
        }
    }
}
