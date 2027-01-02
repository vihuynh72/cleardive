import DiveCore
import Foundation
import Synchronization
import Testing
@testable import ClearDive

/// Sound that can be read again. Every word is a quarter of a second at a level of its own, after a mark.
private enum Voice {
    private static let words = Mutex<[Substring]>([])

    static func say(_ text: String) -> [Float] {
        text.split(separator: " ").flatMap { word -> [Float] in
            let number = words.withLock { all in all.firstIndex(of: word) ?? { all.append(word); return all.count - 1 }() }
            return [Float](repeating: 0.5, count: 40) + [Float](repeating: 0.1 + Float(number) * 0.001, count: 3960)
        }
    }

    static func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0.0005, count: Int(seconds * 16_000)) }
    /// Loud and long enough for a voice, but no word.
    static let noise = [Float](repeating: 0.03, count: 3200)

    static func read(_ sound: [Float]) -> String {
        var found: [Substring] = [], lengths: [Int: Int] = [:]
        for level in sound {
            guard level < 0.4 else { lengths = [:]; continue }
            guard level > 0.09 else { continue }
            let number = Int(((level - 0.1) / 0.001).rounded())
            lengths[number, default: 0] += 1
            if lengths[number] == 2000 { words.withLock { if $0.indices.contains(number) { found.append($0[number]) } } }
        }
        return found.joined(separator: " ")
    }
}

private struct PretendEars: Hearing {
    func areThere(in folder: URL) -> Bool { true }
    func load(from folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws {}
    func glance(_ sound: [Float]) async throws -> String { Voice.read(sound) }
    func read(_ sound: [Float], asText: Bool) async throws -> Heard { Heard(text: Voice.read(sound), other: "") }
    func loadGlance(from folder: URL) async throws {}
    func rest(keepsGlance: Bool) async {}
}

/// A microphone that hears what the test plays.
private final class Tape: SoundSource {
    /// A function that lies in a lock by itself gets another wrapper with every look at it, thousands in the end.
    struct Ear { let hear: @Sendable ([Float], Double) -> Void }
    let ear = Mutex<(ear: Ear?, isOpen: Bool)>((nil, false))
    /// How much a sentence sounds as if it was over, from 0 to 1.
    let sure = Mutex<Float>(0)
    var isOpen: Bool { ear.withLock { $0.isOpen } }

    func start() { ear.withLock { $0.isOpen = true } }
    func stop() { ear.withLock { $0 = (nil, false) } }

    /// Ten times as fast as it was said. The pauses between words are counted in sound, so nothing depends on it.
    func play(_ sound: [Float]) async {
        for start in stride(from: 0, to: sound.count, by: 160) {
            let ear = ear.withLock { $0.isOpen ? $0.ear : nil }
            ear?.hear(Array(sound[start..<min(start + 160, sound.count)]), 16_000)
            if start % 1600 == 0 { try? await Task.sleep(for: .milliseconds(1)) }
        }
    }
}

/// Answers according to what was said last.
private final class PretendModel: DriverSource, Driver {
    let answer: @Sendable (String) -> String, thinking: Duration
    let asked = Mutex<[String]>([]), earlier = Mutex<[Substring]>([])

    init(thinking: Duration = .milliseconds(20), _ answer: @escaping @Sendable (String) -> String) {
        (self.thinking, self.answer) = (thinking, answer)
    }

    func warmUp() async {}
    func next() async throws -> any Driver { self }
    func end() {}
    func look(_ message: String, picture: Data?) -> AsyncThrowingStream<String, Error> {
        let said = message.split(separator: "\n").last { $0.hasPrefix("The person said: ") }.map { String($0.dropFirst(17)) } ?? ""
        asked.withLock { $0.append(said) }
        earlier.withLock { $0 += message.split(separator: "\n").filter { $0.hasPrefix("Earlier: ") } }
        return AsyncThrowingStream { stream in
            let writing = Task { [answer, thinking] in
                try? await Task.sleep(for: thinking)
                if !Task.isCancelled { stream.yield(answer(said)) }
                stream.finish()
            }
            stream.onTermination = { _ in writing.cancel() }
        }
    }
}

/// Writes down what it was to say, and takes a moment for it.
@MainActor private final class PretendMouth: Speaking {
    var said: [String] = [], isSpeaking = false, isThere = true
    /// In hundredths of a second.
    var length = 40
    func fetch() {}
    func getReady() {}
    func say(_ text: String, began: ([Float]) -> Void) async {
        said.append(text)
        isSpeaking = true
        began([])
        for _ in 0..<length where isSpeaking { try? await Task.sleep(for: .milliseconds(10)) }
        isSpeaking = false
    }
    func hush() { isSpeaking = false }
    func rest() {}
}

/// Everything real between the microphone and the mouse, which are both pretend.
@MainActor private final class Stage {
    private final class PretendDesk: WorkingDesk {
        let runner: Runner
        var ticket: Gate.Ticket, isWatching = false, done: [Step] = []
        init(_ runner: Runner) { (self.runner, ticket) = (runner, runner.ticket()) }
        func getReady() async { isWatching = true }
        func begin() { runner.stop(); ticket = runner.ticket() }
        func end() { isWatching = false }
        func see() async throws -> Scene {
            try Task.checkCancellation()
            isWatching = true
            ticket = runner.ticket()
            return Scene(app: "Pretend", title: "\(done.count)", controls: [Control(kind: "button", name: "One", frame: .zero)], picture: nil)
        }
        func carryOut(_ step: Step, in scene: Scene) async throws {
            do { try await runner.run([.move(to: CGPoint(x: done.count + 5, y: 5))], ticket: ticket, givingPointerBack: true) }
            catch ActionError.stopped { throw DeskError.stopped }
            done.append(step)
        }
        func hasReacted() async -> Bool { true }
        func waitForPerson() async {}
    }

    private final class Memory: UserDefaults {
        private var kept: [String: Data] = [:]
        override func data(forKey key: String) -> Data? { kept[key] }
        override func set(_ value: Any?, forKey key: String) { kept[key] = value as? Data }
    }

    private final class PretendEngines: Engines {
        var models: [PretendModel] = [], maySee = true
        override var maySeeScreen: Bool { maySee }
        /// The first model is the default, and the last one stands for all others.
        override func makeSource(_ engine: Engine) -> any DriverSource { engine.name == "Sonnet 5.6" ? models[0] : models.last! }
        override func makeAdviser() -> (any DriverSource)? { nil }
        override func makeFinder() -> Finder? { nil }
        override func makeAgenda() -> Agenda? { nil }
        override func refresh() async -> Bool { false }
    }

    let tape = Tape(), notch = NotchModel(), recorder = HandsTests.Recorder(), mouth = PretendMouth(), focusDesk = PretendFocusDesk()
    private(set) lazy var field = PretendField(recorder)
    let setup: SetupGuide, jobs: Jobs
    private(set) var conversation: Conversation!
    private var engines: PretendEngines!
    var model: String { engines.chosen.name }
    var spending: Spending { engines.spending }
    /// Whether the model may see the screen.
    var maySee: Bool { get { engines.maySee } set { engines.maySee = newValue } }
    private var desk: PretendDesk!, escape: (@MainActor () -> Void)?
    private let folder = FileManager.default.temporaryDirectory.appending(path: "conversation-\(UUID())")

    /// Whether a film plays, whether another app uses the microphone, and whether the mouse was moved lately.
    var isLoud = false, isInACall = false, isMouseInUse = true, deafness: String?
    /// Where another app says that it listens, and whether it runs.
    private let center = NotificationCenter()
    var isDictationThere = true

    init(_ models: PretendModel..., isNew: Bool = false, wakes: Bool = false, longestDictation: Duration = .seconds(900), patience: Int? = 30) {
        let engines = PretendEngines(defaults: Memory(), keychain: Keychain(service: "app.cleardive.tests.none"))
        engines.models = models
        self.engines = engines
        setup = SetupGuide(notch: notch)
        let gate = recorder.gate, hands = Hands(pretending: gate, output: recorder.take)
        let hearing = Listener.Parts(ears: PretendEars(), judge: { [tape] _ in tape.sure.withLock { $0 } }, models: folder, mayListen: { true }) { [tape] hear, _ in
            tape.ear.withLock { $0.ear = Tape.Ear(hear: hear) }
            return tape
        }
        jobs = Jobs(folder: folder.appending(path: "jobs"), projects: { [] })
        conversation = Conversation(notch: notch, setup: setup, engines: engines, jobs: jobs, parts: .init(
            hearing: hearing, second: nil,
            runner: { [weak self] in self?.escape = $0; return Runner(gate: gate, hands: hands, watch: nil) },
            desk: { [weak self] in let desk = PretendDesk($0); self?.desk = desk; return desk },
            isAllowed: { true }, log: WorkLog(folder: folder), vocabulary: Words(file: folder.appending(path: "words.txt")),
            about: AboutMe(file: folder.appending(path: "about me.txt"), copy: folder.appending(path: "rules/about.md")), recall: nil, wakes: { wakes }, isLoud: { [weak self] in self?.isLoud == true }, patience: { patience }, patienceForAnAnswer: 90, staysOn: {}, pace: .milliseconds(20),
            isInACall: { [weak self] in self?.isInACall == true },
            mouth: { [mouth] in mouth }, center: center, isDictationThere: { [weak self] in self?.isDictationThere == true }, longestDictation: longestDictation, deafness: { [weak self] in self?.deafness },
            place: field, corrected: { $0 }, focus: .init(desk: { [focusDesk] _ in focusDesk }, model: { models.last! }, now: { 0 }), isMouseInUse: { [weak self] in self?.isMouseInUse == true },
            isNew: { _ in isNew }))
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    var done: Int { desk.done.count }
    var isWatching: Bool { desk.isWatching }
    /// The first line on the notch.
    var says: String? { notch.copy.rows.first?.text }
    var isThinking: Bool { if case .thinking = notch.state { true } else { false } }

    func open() async {
        conversation.toggle()
        #expect(await soon { self.tape.isOpen })
        await say("", 0.5)
    }

    /// What another app says about itself, and whether it makes this one deaf.
    func other(says what: String, isElsewhere: Bool) async {
        center.post(name: Listener.elsewhere, object: what)
        #expect(await soon { self.conversation.isElsewhere == isElsewhere })
    }

    func say(_ words: String, _ silence: Double = 2) async { await tape.play(Voice.say(words) + Voice.silence(silence)) }

    func pressEscape() {
        recorder.gate.stop()
        escape?()
    }

    /// Whether it becomes true within three seconds.
    func soon(_ isTrue: () -> Bool) async -> Bool {
        for _ in 0..<600 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) }
        return isTrue()
    }

    /// Long enough for anything that is on its way.
    func wait() async { try? await Task.sleep(for: .milliseconds(150)) }
}

/// How hearing, thinking and doing work together.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)), .onAScreen) struct ConversationTests {
    private let click = PretendModel { _ in "click #1\ndone Ok" }

    @Test func aRequestIsDoneOnceWhateverNoiseFollows() async {
        let stage = Stage(click)
        await stage.open()
        await stage.say("open the comments")
        #expect(await stage.soon { stage.done == 1 && stage.says == "Ok" })
        await stage.tape.play(Voice.noise + Voice.silence(3))
        await stage.wait()
        #expect(stage.done == 1 && !stage.isWatching)
    }

    /// The next sentence comes before anybody would call it a new one.
    @Test func theNextSentenceDoesNotRepeatTheFirst() async {
        let stage = Stage(click)
        await stage.open()
        await stage.say("like this post", 1.8)
        #expect(await stage.soon { stage.done == 1 })
        await stage.say("scroll down")
        await stage.wait()
        #expect(stage.done == 1 && click.asked.withLock { $0 } == ["like this post"])
    }

    @Test(arguments: [true, false]) func aStopShowsAndLasts(byClick: Bool) async {
        let slow = PretendModel(thinking: .milliseconds(400)) { _ in "click #1\ndone Ok" }, stage = Stage(slow)
        await stage.open()
        await stage.say("open the comments", 1.7)
        #expect(await stage.soon { stage.isThinking })
        byClick ? stage.conversation.toggle() : stage.pressEscape()
        #expect(await stage.soon { stage.says == "Stopped" })
        // The click and the key can be heard as well.
        await stage.tape.play(Voice.noise + Voice.silence(3))
        try? await Task.sleep(for: .milliseconds(500))
        #expect(stage.done == 0)
    }

    @Test func aRequestEndsTheScrolling() async {
        let stage = Stage(click)
        await stage.open()
        await stage.say("keep scrolling down")
        // It goes on for longer than the microphone waits for a word.
        await stage.say("", 31)
        #expect(stage.tape.isOpen)
        await stage.say("open the comments")
        #expect(await stage.soon { stage.done == 1 })
    }

    @Test func aQuestionTakesAWordThatIsACommandOtherwise() async {
        let model = PretendModel { $0 == "top" ? "click #1\ndone Ok" : "ask The top one or the bottom one?" }, stage = Stage(model)
        await stage.open()
        await stage.say("open the story")
        #expect(await stage.soon { stage.notch.state == .asking("The top one or the bottom one?") })
        await stage.say("", 1)
        await stage.say("top")
        #expect(await stage.soon { stage.done == 1 })
    }

    @Test func theMicrophoneDoesNotWaitForEverForAnAnswer() async {
        let stage = Stage(PretendModel { _ in "ask Which Sam?" })
        await stage.open()
        await stage.say("text sam")
        #expect(await stage.soon { stage.notch.state == .asking("Which Sam?") })
        await stage.say("", 91)
        #expect(await stage.soon { !stage.tape.isOpen && !stage.isWatching && stage.notch.state == .asleep })
    }

    @Test func theNextRequestGoesToTheNewModel() async {
        let old = PretendModel { _ in "done Old" }, stage = Stage(old, click)
        await stage.open()
        // The pause makes the old model think about the beginning.
        await stage.say("switch to", 0.6)
        await stage.say("haiku")
        #expect(await stage.soon { stage.says == "Switched to Haiku 5.5" })
        await stage.say("open the comments")
        #expect(await stage.soon { stage.done == 1 })
    }

    @Test func theFirstSentenceAfterReopeningCounts() async {
        let stage = Stage(click)
        await stage.open()
        await stage.say("next tab", 0.1)
        await stage.wait()
        stage.conversation.toggle()
        #expect(await stage.soon { !stage.tape.isOpen })
        await stage.open()
        await stage.say("open the comments")
        #expect(await stage.soon { stage.done == 1 })
    }

    @Test func theSetupCardClosesTheMicrophone() async {
        let stage = Stage(click)
        await stage.open()
        stage.setup.open()
        stage.setup.close()
        #expect(await stage.soon { !stage.tape.isOpen })
    }

    @Test func saysHowTheJobsAreGoingWithoutAModel() async {
        let stage = Stage(click)
        await stage.open()
        await stage.say("how is it going")
        #expect(await stage.soon { stage.notch.state == .did("No work is going on") })
        await stage.say("stop the job")
        #expect(await stage.soon { stage.notch.state == .did("No work is going on") })
        #expect(click.asked.withLock { $0 } == [])
    }

    /// One answer can lead to the next question, and a wrong one is asked for again. Nothing of it reaches the AI.
    @Test func asksForAKeyOnTheNotch() async {
        let model = PretendModel { _ in "done Ok" }, stage = Stage(model)
        var isOver = false
        stage.conversation.ask(for: "Key", isSecret: true) { _ in }
        #expect(stage.notch.state == .typing("Key", for: .secret))
        stage.conversation.take(typed: nil)
        #expect(stage.notch.state == .asleep)
        stage.conversation.ask(for: "Address") { address in
            try Engines.place(address)
            stage.conversation.ask(for: "Key", ["No key"], isSecret: true) { _ in isOver = true }
        }
        stage.conversation.take(typed: "http://example.com")
        #expect(stage.notch.state == .typing("Address", why: "It begins with https://, or with http://localhost for a server on this Mac", for: .thing))
        stage.conversation.take(typed: "http://localhost:9999/v1")
        #expect(stage.notch.state == .typing("Key", answers: ["No key"], for: .secret) && !isOver)
        stage.notch.onAnswer("No key")
        #expect(isOver && stage.notch.state == .asleep)
        // What is typed next is a request again.
        stage.conversation.type()
        stage.conversation.take(typed: "zoom in")
        #expect(await stage.soon { stage.notch.state == .command("⌘=") })
    }

    @Test func saysOnceWhatTheKeysCost() async {
        let stage = Stage(click)
        for dollars in [7.0, 1, 1] { stage.spending.add((dollars, true)) }
        #expect(await stage.soon { stage.notch.state == .did("Your keys have cost $8.00 of $10 this month") })
    }

    @Test func focusNeedsNoAI() async {
        let stage = Stage(click), talk = stage.conversation!, how = "Say “stop focusing” to end it"
        talk.switchFocus()
        #expect(stage.notch.state == .typing("What are you working on?", why: "Or just press Return", for: .thing) && !talk.focus.isOn)
        // Whoever leaves the field does not want it.
        talk.take(typed: nil)
        #expect(stage.notch.state == .asleep && !talk.focus.isOn)
        talk.switchFocus()
        talk.take(typed: "")
        #expect(stage.notch.state == .did("Focus is on", proof: how) && talk.focus.isOn)
        talk.switchFocus()
        #expect(stage.notch.state == .did("Focused for less than a minute") && !talk.focus.isOn)
        await stage.open()
        await stage.say("focus on my essay")
        #expect(await stage.soon { stage.notch.state == .did("Focusing on your essay", proof: how) })
        await stage.say("stop focusing")
        #expect(await stage.soon { stage.says == "Focused for less than a minute" && !talk.focus.isOn })
        #expect(click.asked.withLock { $0 } == [])
    }

    @Test func aTypedRequestNeedsNoMicrophone() async {
        let model = PretendModel { $0 == "the first" ? "click #1\ndone Ok" : "ask Which one?" }, stage = Stage(model)
        stage.conversation.type()
        #expect(stage.notch.state == .typing())
        stage.conversation.take(typed: "open the comments\n")
        #expect(await stage.soon { stage.notch.state == .typing("Which one?") })
        stage.conversation.take(typed: nil)
        #expect(stage.notch.state == .asking("Which one?"))
        stage.conversation.type()
        #expect(stage.notch.state == .typing("Which one?"))
        stage.conversation.take(typed: "the first")
        #expect(await stage.soon { stage.done == 1 && stage.says == "Ok" })
        #expect(await stage.soon { stage.notch.state == .asleep })
        #expect(!stage.tape.isOpen)

        stage.conversation.type()
        stage.conversation.take(typed: "zoom in")
        #expect(await stage.soon { stage.notch.state == .command("⌘=") })
        #expect(await stage.soon { stage.notch.state == .asleep })
        stage.conversation.type()
        stage.conversation.type()
        #expect(stage.notch.state == .asleep && model.asked.withLock { $0.count } == 2)
    }

    /// Without a click, and in the same breath. Afterwards nobody has to say it again, as long as it is quiet.
    @Test func thePhraseOpensTheMicrophone() async {
        let stage = Stage(click, wakes: true)
        #expect(await stage.soon { stage.tape.isOpen } && stage.notch.state == .asleep)
        await stage.say("open the comments")
        await stage.wait()
        #expect(stage.notch.state == .asleep && click.asked.withLock { $0 } == [])
        await stage.say("hey clear dive open the comments")
        #expect(await stage.soon { stage.done == 1 && stage.says == "Ok" })
        await stage.say("like this post")
        #expect(await stage.soon { stage.done == 2 })
        #expect(click.asked.withLock { $0 } == ["open the comments", "like this post"])
        // A click closes it, but it can be called again.
        #expect(await stage.soon { stage.notch.state == .listening() })
        stage.conversation.toggle()
        #expect(await stage.soon { stage.notch.state == .asleep } && stage.tape.isOpen)
        await stage.say("clear dive zoom in")
        #expect(await stage.soon { stage.notch.state == .command("⌘=") })
    }

    /// Everything is text until the person ends it, apart from a few orders and what they call the app for.
    @Test func typesWhatIsDictated() async {
        let model = PretendModel { "done \($0)" }, stage = Stage(model)
        await stage.open()
        await stage.say("start dictating.")
        #expect(await stage.soon { stage.says == "Dictating" })
        await stage.say("Dear Sam, new line, open the comments.")
        #expect(await stage.soon { stage.field.text == "Dear Sam,\nOpen the comments." })
        await stage.say("It rains.")
        #expect(await stage.soon { stage.field.text == "Dear Sam,\nOpen the comments. It rains." })
        await stage.say("scratch that.")
        #expect(await stage.soon { stage.field.text == "Dear Sam,\nOpen the comments." })
        #expect(model.asked.withLock { $0 } == [])
        await stage.say("Clear Dive, how late is it?")
        #expect(await stage.soon { stage.says == "how late is it?" } && stage.done == 0)
        #expect(await stage.soon { stage.says == "Dictating" })
        await stage.say("Clear Dive is an app.")
        #expect(await stage.soon { stage.field.text == "Dear Sam,\nOpen the comments. Clear Dive is an app." })
        await stage.say("Bye. Stop dictating.")
        #expect(await stage.soon { stage.field.text.hasSuffix("an app. Bye.") && stage.says == nil } && stage.tape.isOpen)
        await stage.say("and now a request")
        #expect(await stage.soon { model.asked.withLock { $0 }.last == "and now a request" })
    }

    /// What somebody says for their text is no order for the AI, also while it works for them.
    @Test func whatIsDictatedNeverReachesTheAI() async {
        let model = PretendModel(thinking: .milliseconds(600)) { "done \($0)" }, stage = Stage(model)
        await stage.open()
        // In one breath, with a pause in it.
        await stage.say("start dictating. It", 0.6)
        await stage.say("rains.")
        #expect(await stage.soon { stage.field.text == "It rains." })
        stage.tape.sure.withLock { $0 = 1 }
        await stage.say("Clear Dive, make that shorter. Then send it.")
        #expect(await stage.soon { stage.isThinking })
        await stage.say("Please delete the old account.", 1)
        #expect(await stage.soon { stage.field.text == "It rains. Please delete the old account." })
        #expect(model.asked.withLock { $0 } == ["make that shorter. Then send it."])
        #expect(await stage.soon { stage.says == "Dictating" })
        // After "send it" something can follow, so it waits for the end of the sentence.
        stage.tape.sure.withLock { $0 = 0 }
        await stage.say("Send it", 0.5)
        await stage.say("to Kim tomorrow.")
        #expect(await stage.soon { stage.field.text.hasSuffix("the old account. Send it to Kim tomorrow.") })
        #expect(model.asked.withLock { $0.count } == 1)
        await stage.say("Send it.")
        #expect(await stage.soon { model.asked.withLock { $0.last } == "send it" })
    }

    /// First only the name, and then the wish in two halves. All of it is for the AI, and the text stays as it is.
    @Test func aCallIsACallToItsEnd() async {
        let model = PretendModel { "done \($0)" }, stage = Stage(model)
        await stage.open()
        await stage.say("start dictating.")
        #expect(await stage.soon { stage.says == "Dictating" })
        stage.tape.sure.withLock { $0 = 1 }
        await stage.say("It rains.")
        #expect(await stage.soon { stage.field.text == "It rains." })
        await stage.say("Clear Dive.", 1)
        stage.tape.sure.withLock { $0 = 0 }
        await stage.say("Make the title bold", 1.8)
        await stage.say("and center it")
        #expect(await stage.soon { model.asked.withLock { $0.last } == "Make the title bold and center it" })
        #expect(await stage.soon { stage.says == "Dictating" } && stage.field.text == "It rains.")
    }

    /// Whoever stops the AI has not said that their text should go.
    @Test func aStopKeepsWhatWasDictatedMeanwhile() async {
        let stage = Stage(PretendModel(thinking: .seconds(5)) { _ in "done" })
        await stage.open()
        await stage.say("start dictating.")
        #expect(await stage.soon { stage.says == "Dictating" })
        stage.tape.sure.withLock { $0 = 1 }
        await stage.say("Clear Dive, make it bold.")
        #expect(await stage.soon { stage.isThinking })
        await stage.say("See you on Friday.", 1)
        await stage.wait()
        #expect(stage.field.text == "")
        await stage.say("stop")
        #expect(await stage.soon { stage.field.text == "See you on Friday." })
    }

    /// The AI was stopped on its way to the field, so nothing that is said later is typed there.
    @Test func aStoppedWishToDictateIsGone() async {
        let model = PretendModel(thinking: .milliseconds(100)) { $0.hasPrefix("reply") ? "dictate\nlook" : "done Ok" }, stage = Stage(model)
        await stage.open()
        await stage.say("reply to Sam and let me dictate")
        #expect(await stage.soon { model.asked.withLock { $0.count } > 1 })
        await stage.say("stop")
        #expect(await stage.soon { stage.notch.state == .listening() })
        await stage.say("open the comments")
        #expect(await stage.soon { stage.says == "Ok" })
        #expect(await stage.soon { stage.notch.state == .listening() } && stage.says != "Dictating")
    }

    /// "Reply to Sam, I'll dictate": the AI brings the caret there, and the words after that are text.
    @Test func dictatesWhereTheAIHasBroughtTheCaret() async {
        let stage = Stage(PretendModel { _ in "click #1\ndictate\ndone Go ahead" })
        await stage.open()
        await stage.say("reply to Sam and let me dictate")
        #expect(await stage.soon { stage.says == "Dictating" } && stage.done == 1 && stage.field.text == "")
        await stage.say("On my way.")
        #expect(await stage.soon { stage.field.text == "On my way." })
    }

    /// Without a field nothing is typed, because the keys would be shortcuts, and nothing is lost.
    @Test func waitsForAField() async {
        let stage = Stage(PretendModel { _ in "done" })
        stage.field.isThere = false
        await stage.open()
        await stage.say("dictate. It rains.")
        #expect(await stage.soon { stage.notch.copy.rows.last?.text == "Click where the text belongs" })
        await stage.wait()
        #expect(stage.recorder.all.isEmpty)
        stage.field.isThere = true
        #expect(await stage.soon { stage.field.text == "It rains." && stage.notch.copy.rows.count == 1 })
        // Escape twice ends it, and so does a click on the notch.
        stage.pressEscape()
        await stage.say("open it")
        #expect(await stage.soon { stage.says != "Dictating" } && stage.field.text == "It rains.")
        stage.conversation.close()
        #expect(await stage.soon { !stage.tape.isOpen })
        stage.conversation.dictate()
        #expect(await stage.soon { stage.tape.isOpen })
        await stage.say("", 0.5)
        #expect(await stage.soon { stage.says == "Dictating" })
        stage.conversation.toggle()
        #expect(await stage.soon { !stage.tape.isOpen } && stage.notch.state == .asleep)
    }

    /// It says answers and questions, but not that something is done. What it says itself, it does not take for a request.
    @Test func answersAloudWhoeverHasCalled() async {
        let model = PretendModel { $0.hasPrefix("how") ? "done About an hour" : $0.hasPrefix("text") ? "ask Which Sam? | Sam Lee | Sam Ortiz" : "click #1\ndone Ok" }
        let stage = Stage(model, wakes: true)
        #expect(await stage.soon { stage.tape.isOpen })
        await stage.say("clear dive open the comments")
        #expect(await stage.soon { stage.done == 1 && stage.says == "Ok" } && stage.mouth.said == [])
        await stage.say("how long does that take")
        #expect(await stage.soon { stage.mouth.isSpeaking } && stage.mouth.said == ["About an hour"])
        await stage.say("about an hour")
        await stage.wait()
        #expect(model.asked.withLock { $0 } == ["open the comments", "how long does that take"])
        #expect(await stage.soon { stage.conversation.talking == nil })
        await stage.say("text them")
        #expect(await stage.soon { stage.mouth.said.last == "Which Sam? Sam Lee or Sam Ortiz?" })
        // Whoever stands there and clicks can read.
        stage.pressEscape()
        #expect(await stage.soon { !stage.mouth.isSpeaking && stage.conversation.talking == nil })
        // And whoever is across the room can still say it.
        stage.mouth.length = 1000
        await stage.say("clear dive how long is that")
        #expect(await stage.soon { stage.mouth.isSpeaking })
        await stage.say("stop")
        #expect(await stage.soon { !stage.mouth.isSpeaking } && stage.mouth.said.last == "About an hour")
        let near = Stage(PretendModel { _ in "done About an hour" })
        await near.open()
        await near.say("how long does that take")
        #expect(await near.soon { near.says == "About an hour" } && near.mouth.said == [])
    }

    /// A model that may not see the screen does not get to know what another one has said about it.
    @Test(arguments: [true, false]) func answersGoOnlyToWhoeverMaySeeTheScreen(maySee: Bool) async {
        let model = PretendModel { "done \($0)" }, stage = Stage(model)
        stage.maySee = maySee
        await stage.open()
        await stage.say("read my mail")
        #expect(await stage.soon { stage.says == "read my mail" })
        await stage.say("open the comments")
        #expect(await stage.soon { model.earlier.withLock { $0.count } == 1 })
        #expect(model.earlier.withLock { $0.first?.hasSuffix(maySee ? "read my mail => read my mail" : ", read my mail") } == true)
    }

    /// In a call the person talks to others. That is no request, and nobody but them gets to hear it.
    @Test func inACallItListensOnlyForOneRequest() async {
        let stage = Stage(click)
        await stage.open()
        await stage.say("open the comments")
        #expect(await stage.soon { stage.done == 1 && stage.says == "Ok" })
        #expect(await stage.soon { stage.notch.state == .listening() } && stage.tape.isOpen)
        // It begins with the microphone open.
        stage.isInACall = true
        await stage.say("hello everybody, can you hear me", 1)
        #expect(await stage.soon { !stage.tape.isOpen && stage.notch.state == .asleep })
        #expect(click.asked.withLock { $0 } == ["open the comments"])
        // A click opens it for one request.
        await stage.open()
        await stage.say("like this post")
        #expect(await stage.soon { stage.done == 2 && !stage.tape.isOpen })
        #expect(await stage.soon { stage.notch.state == .asleep })
    }

    /// Somebody has given a command and talks to a friend now. All of that would go to the model.
    @Test func closesWhenNobodyTalksToIt() async {
        let model = PretendModel { $0.hasPrefix("open") ? "click #1\ndone Ok" : "ignore" }, stage = Stage(model)
        await stage.open()
        // What was meant for it counts anew.
        for (i, words) in ["did you see her", "no she was away", "open the comments", "and what about sam", "he had to work"].enumerated() {
            await stage.say(words, 1.8)
            #expect(await stage.soon { model.asked.withLock { $0.count } == i + 1 && stage.done == (i < 2 ? 0 : 1) })
            await stage.tape.play(Voice.silence(3))
        }
        #expect(stage.tape.isOpen)
        await stage.say("we go without him", 1.8)
        #expect(await stage.soon { !stage.tape.isOpen && stage.notch.state == .asleep })
        await stage.say("open the letter")
        #expect(model.asked.withLock { $0.count } == 6)
    }

    /// The sound of the Mac is the voice of the others.
    @Test func muteMeansTheMicrophoneInACall() async {
        let stage = Stage(click)
        stage.isInACall = true
        await stage.open()
        await stage.say("mute")
        #expect(await stage.soon { stage.done == 1 })
        #expect(click.asked.withLock { $0 } == ["mute"])
    }

    /// With the lid closed the microphone would open and hear nothing.
    @Test func whoeverCannotBeHeardMayType() async {
        let stage = Stage(click)
        stage.deafness = "The lid is closed"
        stage.conversation.toggle()
        #expect(stage.notch.state == .typing(why: "The lid is closed, so type it") && !stage.tape.isOpen)
        stage.conversation.take(typed: "open the comments")
        #expect(await stage.soon { stage.done == 1 && stage.says == "Ok" })
        stage.conversation.dictate()
        #expect(stage.notch.state == .trouble("The lid is closed. Connect a headset, or choose a microphone in the menu under Voice") && !stage.tape.isOpen)
        // They have opened it.
        stage.deafness = nil
        await stage.open()
        #expect(stage.tape.isOpen)
    }

    /// Whatever somebody does at the very moment when a request ends belongs to the next one, and does not stop what is over.
    @Test func theNextRequestCanComeAtOnce() async {
        let stage = Stage(PretendModel { $0.hasPrefix("did") ? "ignore" : "click #1\ndone Ok" }), end = ContinuousClock.now + .seconds(20)
        for words in ["did you see her", "open the comments"] {
            stage.conversation.type()
            stage.conversation.take(typed: words)
            while stage.notch.state.isUnderway, .now < end { await Task.yield() }
        }
        #expect(stage.done == 1 && stage.says == "Ok")
        stage.conversation.toggle()
        #expect(await stage.soon { stage.tape.isOpen })
    }

    /// Whoever reads says nothing for a while.
    @Test func waitsAsLongAsThePersonWants() async {
        let stage = Stage(click, patience: 60)
        await stage.open()
        await stage.tape.play(Voice.silence(31))
        await stage.wait()
        #expect(stage.tape.isOpen)
        await stage.tape.play(Voice.silence(31))
        #expect(await stage.soon { !stage.tape.isOpen })
    }

    /// The work would be given up without the answer.
    @Test func aQuestionWaitsForSomebodyWhoHasToLookItUp() async {
        let stage = Stage(PretendModel { $0 == "the second one" ? "click #2\ndone Ok" : "ask Which one?" })
        await stage.open()
        await stage.say("open the comments")
        #expect(await stage.soon { stage.says == "Which one?" })
        await stage.tape.play(Voice.silence(61))
        await stage.wait()
        #expect(stage.tape.isOpen && stage.says == "Which one?")
        await stage.say("the second one")
        #expect(await stage.soon { stage.done == 1 && stage.says == "Ok" })
    }

    /// Only the person ends it. A call belongs to the others, and after it the microphone is open again.
    @Test func alwaysOnStaysOnUntilAClick() async {
        let stage = Stage(click, patience: nil)
        #expect(await stage.soon { stage.tape.isOpen })
        await stage.tape.play(Voice.silence(61))
        await stage.wait()
        #expect(stage.tape.isOpen)
        stage.isInACall = true
        await stage.say("open the comments")
        #expect(await stage.soon { !stage.tape.isOpen })
        stage.isInACall = false
        #expect(await stage.soon { stage.tape.isOpen })
        stage.conversation.toggle()
        #expect(await stage.soon { !stage.tape.isOpen })
        await stage.wait()
        #expect(!stage.tape.isOpen)
    }

    /// Somebody else is spoken to, so nothing of it goes to the AI until it is called.
    @Test func alwaysOnWaitsForItsNameWhileOthersTalk() async {
        let model = PretendModel { $0 == "open the comments" ? "click #1\ndone Ok" : "ignore" }, stage = Stage(model, patience: nil)
        #expect(await stage.soon { stage.tape.isOpen })
        await stage.say("", 0.5)
        for (number, words) in ["did you see that", "it was so good", "we should go again"].enumerated() {
            await stage.say(words)
            #expect(await stage.soon { model.asked.withLock { $0.count } == number + 1 && !stage.isThinking })
        }
        #expect(await stage.soon { stage.notch.state == .did("Say “Clear Dive” when you need me") }, "\(stage.notch.state) \(stage.tape.isOpen)")
        await stage.say("and then we had dinner")
        await stage.wait()
        #expect(model.asked.withLock { $0.count } == 3)
        await stage.say("hey clear dive open the comments")
        #expect(await stage.soon { stage.done == 1 })
    }

    /// Somebody dictates into another app, and that one says so.
    @Test func whatIsSaidToAnotherAppIsNotHeard() async {
        let stage = Stage(click)
        await stage.open()
        // After a pause it was meant for this one, also when nobody has waited for the end of it.
        await stage.say("open the comments", 0.4)
        await stage.other(says: "begin", isElsewhere: true)
        await stage.say("dear sam i am late")
        #expect(await stage.soon { stage.done == 1 && stage.says == "Ok" })
        // Half a minute without a word would close the microphone.
        await stage.tape.play(Voice.silence(31))
        await stage.other(says: "end", isElsewhere: false)
        #expect(stage.tape.isOpen)
        // Without a pause the rest of it goes there.
        await stage.say("like the", 0)
        await stage.other(says: "begin", isElsewhere: true)
        await stage.say("weather here")
        await stage.other(says: "end", isElsewhere: false)
        await stage.say("like this post")
        #expect(await stage.soon { stage.done == 2 })
        #expect(click.asked.withLock { $0 } == ["open the comments", "like this post"])
    }

    /// The other app can have gone without a word, or forget to say it. And without that app nobody can say it at all.
    @Test(arguments: [true, false]) func listensAgainWithoutTheOtherApp(hasGone: Bool) async {
        let stage = Stage(click, longestDictation: hasGone ? .seconds(900) : .milliseconds(20))
        await stage.open()
        await stage.other(says: "begin", isElsewhere: true)
        await stage.other(says: "stop", isElsewhere: true)
        stage.isDictationThere = !hasGone
        #expect(await stage.soon { !stage.conversation.isElsewhere })
        await stage.say("open the comments")
        #expect(await stage.soon { stage.done == 1 })
        guard hasGone else { return }
        await stage.other(says: "begin", isElsewhere: false)
        await stage.wait()
        #expect(!stage.conversation.isElsewhere)
    }

    /// One paragraph follows the other, from wherever somebody has asked for it, and a stop or a click ends all of them.
    @Test func readsAloudUntilSomebodySaysStop() async throws {
        let stage = Stage(click)
        await stage.open()
        stage.mouth.length = 20
        for text in ["One.", "Two, 3–4 %.\nAnd a half."] { try stage.conversation.recite(text) }
        #expect(await stage.soon { stage.mouth.said == ["One.", "Two, 3 to 4 %.", "And a half."] && stage.conversation.talking == nil })
        stage.mouth.length = 1000
        for text in ["Three.", "Four."] { try stage.conversation.recite(text) }
        #expect(await stage.soon { stage.mouth.isSpeaking })
        // Nobody says anything for half a minute, because they listen.
        await stage.tape.play(Voice.silence(31))
        #expect(stage.tape.isOpen && stage.mouth.isSpeaking)
        await stage.say("stop")
        #expect(await stage.soon { stage.conversation.talking == nil } && stage.mouth.said.last == "Three.")
        try stage.conversation.recite("Five.")
        #expect(await stage.soon { stage.mouth.isSpeaking })
        stage.conversation.toggle()
        #expect(await stage.soon { !stage.mouth.isSpeaking } && stage.tape.isOpen)
        // The model hears why nothing can be heard.
        stage.isInACall = true
        #expect(throws: DeskError.self) { try stage.conversation.recite("Six.") }
        (stage.isInACall, stage.mouth.isThere) = (false, false)
        #expect(throws: DeskError.self) { try stage.conversation.recite("Seven.") }
        #expect(stage.mouth.said.last == "Five.")
    }

    /// The microphone does not stay open for half a minute after somebody has said that this was all. Work goes on without it.
    @Test func closesWhenThatWasAll() async {
        let stage = Stage(PretendModel(thinking: .milliseconds(1500)) { _ in "click #1\ndone Ok" })
        await stage.open()
        await stage.say("that's all thank you")
        #expect(await stage.soon { !stage.tape.isOpen } && stage.notch.state == .asleep)
        await stage.open()
        // Long enough that what follows is a sentence of its own.
        await stage.say("open the comments", 4)
        #expect(await stage.soon { stage.isThinking })
        await stage.say("that's all")
        #expect(await stage.soon { !stage.tape.isOpen })
        #expect(await stage.soon { stage.done == 1 })
    }

    /// Also when nothing but the menu was asked for. What comes next is for the others.
    @Test func theMenuEndsARequestInACall() async {
        let stage = Stage(click)
        var opened = 0
        stage.conversation.openMenu = { opened += 1 }
        stage.isInACall = true
        await stage.open()
        await stage.say("show me your settings")
        #expect(await stage.soon { opened == 1 && !stage.tape.isOpen })
        #expect(click.asked.withLock { $0.isEmpty })
    }

    @Test func nothingIsSaidIntoACall() async {
        let stage = Stage(PretendModel { _ in "done About an hour" }, wakes: true)
        stage.isInACall = true
        #expect(await stage.soon { stage.tape.isOpen })
        await stage.say("clear dive how long does that take")
        #expect(await stage.soon { stage.says == "About an hour" })
        await stage.wait()
        #expect(stage.mouth.said == [])
    }

    /// What a film says is no request, so each one needs the phrase while it plays.
    @Test func everyRequestNeedsThePhraseDuringAFilm() async {
        let stage = Stage(click, wakes: true)
        stage.isLoud = true
        #expect(await stage.soon { stage.tape.isOpen })
        await stage.say("clear dive open the comments")
        #expect(await stage.soon { stage.done == 1 })
        await stage.say("you will never find him")
        await stage.wait()
        #expect(click.asked.withLock { $0 } == ["open the comments"])
        await stage.say("clear dive like this post")
        #expect(await stage.soon { stage.done == 2 })
    }

    /// "And the day after?" means nothing to a model that has not heard what came before.
    @Test func theNextRequestKnowsWhatCameBefore() async {
        let slow = PretendModel(thinking: .milliseconds(300)) { $0 == "stay" ? "" : "click #1\ndone $210" }, stage = Stage(slow)
        for (words, done) in [("find a flight", 1), ("and to Rome", 2), ("the day after", 3)] {
            stage.conversation.type()
            stage.conversation.take(typed: words)
            if done == 2 {
                #expect(await stage.soon { slow.asked.withLock { $0.count } == 2 })
                stage.conversation.toggle()
            } else {
                #expect(await stage.soon { stage.says == "$210" })
            }
        }
        let ends = slow.earlier.withLock { $0 }.map { String($0.drop { $0 != "," }) }
        #expect(ends == [", find a flight => $210", ", find a flight => $210", ", and to Rome => The person stopped it."])
    }

    /// The microphone closes, and the work goes on.
    @Test func whatIsTypedDuringTheWorkBelongsToIt() async {
        let slow = PretendModel(thinking: .seconds(1)) { _ in "click #1\ndone Ok" }, stage = Stage(slow)
        await stage.open()
        await stage.say("open the comments")
        #expect(await stage.soon { stage.isThinking })
        stage.conversation.type()
        #expect(await stage.soon { !stage.tape.isOpen })
        stage.conversation.take(typed: "the second ones")
        #expect(await stage.soon { stage.done == 1 && stage.says == "Ok" })
        #expect(slow.asked.withLock { $0 } == ["open the comments", "the second ones"])
    }

    @Test func bothHalvesOfASentenceCount() async {
        let stage = Stage(click)
        await stage.open()
        await stage.say("scroll down a bit and open the second story")
        #expect(await stage.soon { stage.done == 1 })
        #expect(click.asked.withLock { $0 } == ["and open the second story"])
    }

    @Test func aCommandAfterACommandNeedsNoModel() async {
        let stage = Stage(click)
        await stage.open()
        await stage.say("scroll down a bit and zoom in")
        #expect(await stage.soon { stage.notch.state == .command("⌘=") })
        #expect(click.asked.withLock { $0 } == [])
    }

    @Test func anOkayIsNoRequest() async {
        let slow = PretendModel(thinking: .milliseconds(300)) { _ in "click #1\ndone Ok" }, stage = Stage(slow)
        await stage.open()
        await stage.say("okay")
        await stage.say("open the comments")
        #expect(await stage.soon { stage.isThinking })
        await stage.say("okay thanks")
        #expect(await stage.soon { stage.done == 1 })
        #expect(slow.asked.withLock { $0 } == ["open the comments"])
    }

    @Test func aStopRightAfterARequestEndsIt() async {
        let slow = PretendModel(thinking: .milliseconds(400)) { _ in "click #1\ndone Ok" }, stage = Stage(slow)
        await stage.open()
        await stage.say("open the comments", 1.7)
        await stage.say("stop")
        #expect(await stage.soon { stage.says == "Stopped" })
        try? await Task.sleep(for: .milliseconds(500))
        #expect(stage.done == 0)
    }

    /// A click on an answer goes to the model like a spoken one, also when it is a command otherwise.
    @Test(arguments: [true, false]) func aClickAnswersAQuestion(isSpoken: Bool) async {
        let model = PretendModel { $0 == "Top" ? "click #1\ndone Ok" : "ask Which one? | Top | Bottom" }, stage = Stage(model)
        if isSpoken {
            await stage.open()
            await stage.say("open the story")
        } else {
            stage.conversation.type()
            stage.conversation.take(typed: "open the story")
        }
        #expect(await stage.soon { stage.notch.copy.rows.contains { $0.text == "Top|Bottom" } })
        stage.notch.onAnswer("Top")
        #expect(stage.notch.state == .asking("Which one?", answers: ["Top", "Bottom"], picked: "Top"))
        #expect(await stage.soon { stage.done == 1 && stage.says == "Ok" })
        #expect(model.asked.withLock { $0 } == ["open the story", "Top"])
    }

    @Test func theFirstTimesItSaysHowToBeginAndHowToEnd() async {
        let stage = Stage(PretendModel(thinking: .milliseconds(100)) { _ in "click #1\nsay Opening the story\nlook" }, isNew: true)
        await stage.open()
        #expect(stage.says == "Say what you want")
        await stage.say("open the story")
        #expect(await stage.soon { stage.notch.copy.rows.map(\.text) == ["Opening the story", "Say “stop” to end it"] })
        stage.conversation.toggle()
        #expect(await stage.soon { stage.notch.state == .listening() })
    }

    @Test func aCommandShowsItsWordAndNothingOpens() async {
        let stage = Stage(click)
        await stage.open()
        await stage.say("new tab")
        #expect(await stage.soon { stage.notch.state == .command("New") })
        #expect(stage.notch.size.height == stage.notch.layout.closed.height)
        #expect(await stage.soon { stage.notch.state == .listening() })
    }

    @Test func aCommandDuringTheWorkLeavesTheTitle() async {
        let stage = Stage(PretendModel(thinking: .seconds(1)) { _ in "say Reading the story\nlook" })
        await stage.open()
        await stage.say("read the story")
        #expect(await stage.soon { stage.says == "Reading the story" })
        var shown: [NotchState] = []
        let watch = stage.notch.$state.sink { shown.append($0) }
        // Without a pause it would belong to the sentence before it.
        await stage.say("", 2)
        await stage.say("new tab")
        #expect(await stage.soon { stage.recorder.types.contains(.keyDown) })
        #expect(!shown.contains(.command("New")) && stage.says == "Reading the story")
        watch.cancel()
    }

    /// Nothing takes away what somebody reads. But a pointer that only lies there reads nothing.
    @Test(arguments: [true, false]) func aResultStaysUnderThePointer(isLeft: Bool) async {
        let stage = Stage(PretendModel { _ in "done Ok" })
        stage.notch.pointer(true) { .peek }
        #expect(await stage.soon { stage.notch.isPointerOn })
        stage.conversation.type()
        stage.conversation.take(typed: "open the story")
        #expect(await stage.soon { stage.says == "Ok" })
        try? await Task.sleep(for: .seconds(2.8))
        #expect(stage.says == "Ok")
        if isLeft { stage.notch.pointer(false) { .peek } } else { stage.isMouseInUse = false }
        #expect(await stage.soon { stage.notch.state == .asleep })
    }
}
