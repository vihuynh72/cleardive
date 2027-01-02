import AppKit
import DiveCore
import Testing
@testable import ClearDive

@MainActor @Suite final class DrawerTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "drawer-\(UUID())")
    private let notch = NotchModel()
    private var called: [String] = []
    private lazy var defaults = UserDefaults(suiteName: folder.lastPathComponent)!
    private lazy var log = WorkLog(folder: folder.appending(path: "log"))
    private lazy var about = AboutMe(file: folder.appending(path: "about me.txt"), copy: folder.appending(path: "copy.md"))
    private lazy var words = Words(file: folder.appending(path: "words.txt"))
    private lazy var jobs = Jobs(folder: folder.appending(path: "jobs"), projects: { [] })
    private lazy var drawer = {
        notch.announce = { _ in }
        notch.layout = NotchLayout(screenWidth: 1512, left: 663.5, right: 663.5, inset: 32, menuBar: 33)
        let drawer = Drawer(notch: notch, setup: SetupGuide(notch: notch), engines: Engines(defaults: defaults, keychain: Keychain(service: "app.cleardive.tests.none")),
                            jobs: jobs, log: log, about: about, words: words, defaults: defaults, isReady: { true })
        drawer.acts = .init(checkVoice: { [unowned self] in called.append("check") }, doze: { [unowned self] in called.append("doze") }, stayOn: { [unowned self] in called.append("stay on") }, setUp: { [unowned self] in called.append("set up") })
        return drawer
    }()

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// The names of what can be pressed on the page that is on show, with a line between the groups.
    private var names: [String] {
        drawer.way.last.map { drawer.sheet(of: $0).items.compactMap { if case .line = $0 { "-" } else { $0.name } } } ?? []
    }

    private func value(_ name: String) -> String {
        for case .row(_, name, let value, _, let end, _) in drawer.sheet(of: drawer.way.last!).items { if case .isOn(let isOn) = end { return isOn ? "on" : "off" } else { return value } }
        return "?"
    }

    /// As somebody does who says it.
    private func say(_ words: String) { drawer.act(named: words)?() ?? { Issue.record("nothing is called \(words)") }() }

    @Test func everythingHasItsPlace() {
        #expect(AppDelegate.icon?.size == CGSize(width: 18, height: 18) && AppDelegate.icon?.isTemplate == true)
        #expect(names.isEmpty && drawer.act(named: "Model") == nil)
        drawer.open()
        #expect(names == ["Today", "Jobs", "-", "Focus", "Keep listening", "Model", "Voice", "About me", "Permissions", "-", "What you can say", "Quit Clear Dive"])
        #expect(["Today", "Jobs", "Model", "About me", "Permissions"].map(value) == ["nothing yet", "none", "Sonnet 5.6", "0 facts", "all on"])
        // The notch stays open under it, wherever the pointer is.
        #expect(notch.state == .peek)
        notch.pointer(false) { .peek }
        #expect(notch.state == .peek && drawer.isOpen)
        // Everything that it promises there without AI is understood without AI.
        say("what you can say")
        let phrases = drawer.sheet(of: .phrases).list.compactMap { if case .text(let text, _, _) = $0 { text } else { nil } }
        for phrase in phrases.prefix(7).flatMap({ $0.matches(of: #/“([^”]+)”/#).map { String($0.output.1) } }) where phrase != "Click Sign in" {
            #expect(CommandMatcher.match(phrase, isApp: { $0 == "Safari" }) ?? CommandMatcher.pick(in: phrase) != nil, "\(phrase)")
        }
        drawer.open()
        #expect(names.first == "Today")
        #expect(value("Focus") == "off")
        drawer.acts.focused = { "your essay, 12 min" }
        #expect(value("Focus") == "on" && drawer.act(named: "focus") == nil && drawer.act(named: "turn off focus") != nil)
        say("Permissions")
        #expect(called == ["set up"] && !drawer.isOpen && notch.state == .asleep)
    }

    @Test func isUsedByVoiceToo() {
        drawer.open()
        say("Open the model.")
        #expect(names == ["Sonnet 5.6", "Sonnet 5.5", "Haiku 5.5", "Opus 5.6", "Fable 5.2", "-", "For hard parts", "Add a model"])
        say("Okay, Opus 5.6")
        #expect(drawer.engines.chosen.name == "Opus 5.6")
        say("go back")
        #expect(value("Model") == "Opus 5.6")
        say("voice")
        #expect(names == ["Listen for “Clear Dive”", "Microphone", "-", "My words", "Check how well it hears me", "Keep recordings for 3 days"])
        say("listen for clear dive")
        #expect(value("Listen for “Clear Dive”") == "on" && names[1] == "Answer aloud when called" && called == ["doze"])
        // It was "close it", and the app below would have closed its window.
        #expect(drawer.act(named: "Close in.") == nil && drawer.act(named: "Close in.", isLoose: true) != nil)
        drawer.act(named: "my crow phone", isLoose: true)?()
        #expect(names.first == "Automatic")
        for words in ["scroll down", "open voice memos", "stop", "what is on the screen"] { #expect(drawer.act(named: words, isLoose: true) == nil, "\(words)") }
        drawer.back()
        say("back")
        say("back")
        #expect(!drawer.isOpen)
    }

    /// What sounds like a line of the menu can be a question, and the name of a switch is no wish to turn it off.
    @Test func aQuestionSwitchesNothing() {
        drawer.open()
        for (page, questions) in [("voice", ["do you keep recordings for three days", "are you listening for clear dive", "check how it hears me"]),
                                  ("about me", ["Does Claude Code know it too?"]), ("model", ["add a mode", "open a I"])] {
            say(page)
            for words in questions { #expect(drawer.act(named: words, isLoose: true) == nil, "\(words)") }
            drawer.back()
        }
        #expect(value("Keep listening") == "5 minutes")
        say("keep listening")
        say("always")
        #expect(called == ["stay on"])
        drawer.back()
        #expect(value("Keep listening") == "Always")
        say("voice")
        #expect(drawer.act(named: "turn off listen for clear dive") == nil)
        say("Turn on listen for clear dive.")
        #expect(value("Listen for “Clear Dive”") == "on" && drawer.act(named: "listen for clear dive", isLoose: true) == nil)
        say("switch listen for clear dive off")
        #expect(value("Listen for “Clear Dive”") == "off")
        // The ear on the notch.
        drawer.switchItsName()
        #expect(value("Listen for “Clear Dive”") == "on" && drawer.hearsItsName && called.last == "doze")
    }

    @Test func aPageKnowsWhatHappensToTheJobs() {
        var changes = 0
        let watch = drawer.objectWillChange.sink { changes += 1 }
        jobs.changes.send()
        #expect(changes == 0)
        drawer.open()
        changes = 0
        jobs.changes.send()
        #expect(changes == 1)
        watch.cancel()
    }

    @Test func remembersTheDay() throws {
        for (words, result) in [("one", "It is one."), ("two", "Two \"and\"\na half"), ("three", "")] {
            log.write(.saying("Counting"), for: words)
            log.write(words == "two" ? .failed(result) : .finished(result), for: words)
        }
        drawer.open()
        #expect(value("Today") == "3 done")
        say("Today")
        #expect(names == ["Done", "Two \"and\" a half", "It is one"] && value("Done") == log.today().last?.end?.time.clock)
        guard case .row(let icon, _, _, _, _, let open) = drawer.sheet(of: .today).items[1] else {
            Issue.record("There is no row")
            return
        }
        open()
        let sheet = drawer.sheet(of: drawer.way.last!), texts = sheet.list.compactMap { if case .text(let text, _, _) = $0 { text } else { nil } }
        #expect(icon == "exclamationmark" && texts == ["“two”", "Counting", "Two \"and\"\na half"] && sheet.corner?.name == "Copy")
    }

    @Test func forgetsWhatItIsToldToForget() throws {
        for fact in ["Team: the hackathon crew", "Coffee: with oat milk"] { #expect(about.remember(fact, said: "remember that \(fact)")) }
        drawer.open()
        #expect(value("About me") == "2 facts")
        say("about me")
        for case .fact(let fact, let forget) in drawer.sheet(of: .about).list where fact.hasPrefix("Team") { forget() }
        #expect(about.facts.count == 1 && about.facts[0].hasPrefix("Coffee"))
        say("Claude Code knows it too")
        for word in ["Cognee", "Paradev"] { words.learn(word) }
        for page in ["back", "voice", "my words"] { say(page) }
        for case .fact("Cognee", let forget) in drawer.sheet(of: .words).list { forget() }
        #expect(words.all == ["Paradev"])
        #expect(try about.isShared && String(contentsOf: about.copy, encoding: .utf8).contains("- Coffee"))
    }

    @Test func makesRoomForARequest() {
        notch.state = .working("Opening it", since: 0)
        drawer.open()
        // It goes on being the same work while the person has the mouse, which they need for the menu.
        for state in [.paused("Opening it", after: 2), .working("Opening it", part: "Page 2", since: 0), .did("It is open"), .asleep] as [NotchState] {
            notch.state = state
            #expect(drawer.isOpen, "\(state)")
        }
        #expect(notch.state == .peek)
        // News of a job, and a call from across the room, which can be for a line of it.
        for state in [.did("The website is done"), .listening(), .command("Down"), .asleep] as [NotchState] {
            notch.state = state
            #expect(drawer.isOpen, "\(state)")
        }
        // The AI has to see what is below it.
        notch.state = .thinking(since: 0)
        #expect(!drawer.isOpen)
    }
}
