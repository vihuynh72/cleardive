import AppKit
import Combine
import DiveCore
import SwiftUI

/// Everything beside the work itself: what was done, the jobs, and the settings with their values. It grows out of the lower
/// edge of the open notch, and shows one page at a time.
@MainActor
final class Drawer: ObservableObject {
    /// A job by its folder, and a request by its place in the list.
    enum Page: Equatable { case home, today, request(Int), jobs, job(URL), model, providers, newcomers, trial, thinkers, voice, patience, microphone, words, about, phrases }

    /// What stands on a page. Whoever draws it and whoever hears its words read the same.
    enum Item {
        enum End { case none, page, isOn(Bool) }
        case row(String, String, value: String = "", isFigure: Bool = false, end: End = .none, act: @MainActor () -> Void)
        /// One of several, of which only one can count.
        case choice(String, value: String = "", isChosen: Bool, act: @MainActor () -> Void)
        case text(String, icon: String? = nil, isQuiet: Bool = true)
        /// Something that it has learned, and how it is forgotten.
        case fact(String, forget: @MainActor () -> Void)
        case heading(String), line

        /// What somebody says to press it.
        var name: String? { switch self { case .row(_, let name, _, _, _, _), .choice(let name, _, _, _): name; default: nil } }
        var act: (@MainActor () -> Void)? { switch self { case .row(_, _, _, _, _, let act), .choice(_, _, _, let act): act; default: nil } }
        /// Its value says so, and not its name.
        var removes: Bool { if case .row(_, _, let value, _, _, _) = self { value.hasPrefix("remove") } else { false } }
        /// Nil for what is no switch.
        var isOn: Bool? { if case .row(_, _, _, _, .isOn(let isOn), _) = self { isOn } else { nil } }
        /// Whether it only leads to another page, or chooses. The rest does something that nobody may have meant.
        var canBeMisheard: Bool { switch self { case .choice, .row(_, _, _, _, .page, _): true; default: false } }
    }

    struct Sheet {
        var title = ""
        /// What can be done with all of it.
        var corner: (icon: String, name: String, act: @MainActor () -> Void)?
        /// In the middle stands what can be long.
        var top: [Item] = [], list: [Item] = [], bottom: [Item] = []
        var items: [Item] { top + list + bottom }
    }

    /// What its lines call.
    struct Acts { var checkVoice = {}, doze = {}, stayOn = {}, setUp = {}; var ask: (_ thing: String, _ answers: [String], _ why: String, _ isSecret: Bool, _ use: @escaping (String) throws -> Void) -> Void = { _, _, _, _, _ in }; var focus = {}; /// What for and since when, while it is on.
        var focused: () -> String? = { nil } }

    /// The way to the page that is on show. Empty while it is closed.
    @Published private(set) var way: [Page] = []
    /// Whether the last step led further in, because a page comes from the side where it lies.
    private(set) var goesIn = true
    /// What was asked for today, the newest first, and whether everything is allowed. Both are looked up when it opens.
    private(set) var requests: [PastRequest] = [], isAllowed = true
    var acts = Acts()
    /// What somebody adds at the moment, and a key that does not tell whose it is.
    var newcomer: Newcomer?, unclear = ""

    let notch: NotchModel, engines: Engines, jobs: Jobs, about: AboutMe, words: Words, defaults: UserDefaults
    private let setup: SetupGuide, log: WorkLog, isReady: () -> Bool
    private var watch: AnyCancellable?, work: AnyCancellable?, outside: Any?
    /// When a click elsewhere has closed it.
    private var left = Date.distantPast

    init(notch: NotchModel, setup: SetupGuide, engines: Engines, jobs: Jobs, log: WorkLog = WorkLog(), about: AboutMe = AboutMe(),
         words: Words = Words(), defaults: UserDefaults = .standard, isReady: @escaping () -> Bool = { Permissions.here().next == nil }) {
        (self.notch, self.setup, self.engines, self.jobs, self.log) = (notch, setup, engines, jobs, log)
        (self.about, self.words, self.defaults, self.isReady) = (about, words, defaults, isReady)
        // The AI has to see what lies below it. Work that goes on already leaves it open.
        watch = notch.$state.sink { [weak self] new in
            guard let self, isOpen else { return }
            let isGoingOn = switch notch.state { case .thinking, .working, .paused, .asking: true; default: false }
            if new == .setup || !isGoingOn && new.isUnderway { close() }
        }
        work = jobs.changes.sink { [weak self] in if self?.isOpen == true { self?.change() } }
    }

    var isOpen: Bool { !way.isEmpty }

    /// The icon in the menu bar belongs to macOS, so a click on it counts as one elsewhere first.
    func toggle() { if isOpen { close() } else if Date.now > left + 0.5 { open() } }

    func open() {
        guard notch.state != .setup else { return }
        // Whoever asks for it on another page wants the first one.
        if isOpen {
            goesIn = false
            return withAnimation(.notch(0.2)) { way = [.home] }
        }
        (requests, isAllowed) = (log.today().filter { $0.end != nil }.reversed(), isReady())
        notch.holdsDrawer = true
        // Whoever is quick clicks before it has opened under the pointer.
        if notch.state == .asleep { notch.state = setup.isUnderway ? .halfway : .peek }
        go(to: .home)
        // It never has the keyboard, so it only looks on. The hands of the AI click elsewhere too.
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != HandsMark.value else { return }
            if event.type != .keyDown { self?.left = .now }
            if event.type != .keyDown || event.keyCode == 53 { self?.close() }
        }
    }

    func close() {
        outside.map(NSEvent.removeMonitor)
        outside = nil
        (way, newcomer, unclear) = ([], nil, "")
        notch.holdsDrawer = false
    }

    func go(to page: Page) {
        goesIn = true
        withAnimation(.notch(0.2)) { way.append(page) }
        // Ollama or LM Studio may have been started or stopped since.
        if page == .model { Task { if await engines.refresh() { change() } } }
    }

    /// From the first page there is no way back but out.
    func back() {
        guard way.count > 1 else { return close() }
        goesIn = false
        withAnimation(.notch(0.2)) { _ = way.popLast() }
    }

    /// What somebody means who says the name of a line, or "back" and "close". Nil when nothing on the page is called that.
    /// `isLoose` when it may be misheard, and then only one line may sound like it.
    func act(named said: String, isLoose: Bool = false) -> (@MainActor () -> Void)? {
        guard let page = way.last else { return nil }
        // Without the small words around it, in both of them.
        func letters(_ text: String) -> String { CommandMatcher.request(in: text).lowercased().filter { $0.isLetter || $0.isNumber } }
        let small = #/(?i)\b(?:open|show|click|press|choose|pick|take|use|go to|switch to|turn|switch)(?: on| off)?(?: the)? (?=\S)|\s(?:on|off)\W*$/#
        let name = letters(said.replacing(small, with: "")), isOff = said.contains(#/(?i)\boff\b/#)
        guard !name.isEmpty else { return nil }
        // A name alone does not say that something goes for good, nor that a switch goes off.
        let lines = sheet(of: page).items.filter { item in item.isOn.map { $0 == isOff } ?? !(isOff || item.removes) }
            .compactMap { item in item.name.map { (name: letters($0), act: item.act!, canBeMisheard: item.canBeMisheard) } }
        let ways = [("back", back), ("goback", back)] + ["close", "closeit", "closethis", "closethemenu", "closeyourmenu", "closethesettings", "closeyoursettings"].map { ($0, close) }
        if let act = lines.first(where: { $0.name == name })?.act ?? ways.first(where: { $0.0 == name })?.1 { return act }
        guard isLoose else { return nil }
        if ways.contains(where: { SentenceReader.areAlike($0.0, name) }) { return name.first == "c" ? close : back }
        let alike = lines.filter { $0.canBeMisheard && SentenceReader.areAlike($0.name, name) }
        return alike.count == 1 ? alike[0].act : nil
    }

    /// Its lines show what they have changed.
    func change(_ act: () -> Void = {}) {
        act()
        objectWillChange.send()
    }

    /// For what goes on in another window.
    private func leave(_ act: () -> Void) {
        close()
        act()
    }

    private func copy(_ text: String) {
        Clipboard.leave(text)
        close()
    }

    /// Whether it comes when somebody says its name. The ear on the notch switches it too.
    var hearsItsName: Bool { defaults.bool(forKey: Listener.setting) }

    func switchItsName() {
        toggle(Listener.setting, from: hearsItsName)
        acts.doze()
    }

    private func toggle(_ setting: String, from isOn: Bool) { change { defaults.set(!isOn, forKey: setting) } }

    // MARK: - The pages

    func sheet(of page: Page) -> Sheet {
        switch page {
        case .home: home
        case .today: today
        case .request(let number): requests.indices.contains(number) ? sheet(of: requests[number]) : Sheet()
        case .jobs: allJobs
        case .job(let folder): jobs.runners.first { $0.folder == folder }.map(sheet) ?? Sheet()
        case .model: models
        case .providers: providers
        case .newcomers: newcomers
        case .trial: trial
        case .thinkers: thinkers
        case .voice: voice
        case .patience: lengths
        case .microphone: microphones
        case .words: vocabulary
        case .about: facts
        case .phrases: phrases
        }
    }

    private var home: Sheet {
        let all = jobs.runners, stuck = all.count { if case .stuck = $0.record.job.state { true } else { false } }, going = jobs.going.count
        let standing = stuck > 0 ? "\(stuck) stuck" : going > 0 ? "\(going) going on" : all.isEmpty ? "none" : "\(all.count) done"
        return Sheet(top: [
            .row("clock", "Today", value: requests.isEmpty ? "nothing yet" : "\(requests.count) done", end: .page) { self.go(to: .today) },
            .row("checklist", "Jobs", value: standing, end: .page) { self.go(to: .jobs) },
            .line,
            .row("scope", "Focus", value: acts.focused() ?? "", end: .isOn(acts.focused() != nil)) { self.leave(self.acts.focus) },
            .row("timer", "Keep listening", value: Listener.patience(in: defaults).map { seconds in Self.allLengths.first { $0.0 == seconds }?.1 ?? "" } ?? "Always", end: .page) { self.go(to: .patience) },
            .row("cpu", "Model", value: engines.chosen.name, end: .page) { self.go(to: .model) },
            .row("waveform", "Voice", value: InputDevice.standing, end: .page) { self.go(to: .voice) },
            .row("person.text.rectangle", "About me", value: "\(about.facts.count) facts", end: .page) { self.go(to: .about) },
            .row("hand.raised", "Permissions", value: isAllowed ? "all on" : "one is missing") { self.leave(self.acts.setUp) },
            .line,
            .row("quote.bubble", "What you can say", end: .page) { self.go(to: .phrases) },
            // Whoever quits it does not want to see it again in five minutes. Jobs go on the next time that it is opened.
            .row("power", "Quit Clear Dive") {
                Power.reopensApp(false)
                NSApp.terminate(nil)
            },
            .text("Version of \(Self.version)"),
        ])
    }

    /// When the app that runs was built, so that anybody can see whether it is the newest.
    private static let version = ((try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .now)
        .formatted(.dateTime.month().day().hour().minute())

    private var today: Sheet {
        Sheet(title: "Today", top: requests.isEmpty ? [.text("What you ask for stands here, with how it ended")] : [], list: requests.enumerated().map { i, request in
            .row(request.hasWorked ? "checkmark" : "exclamationmark", request.end!.text.inOneLine, value: request.end!.time.clock, isFigure: true) { self.go(to: .request(i)) }
        })
    }

    private func sheet(of request: PastRequest) -> Sheet {
        let end = request.end.map { Item.text($0.text, icon: request.hasWorked ? "checkmark" : "exclamationmark", isQuiet: false) }
        return Sheet(title: request.time.clock, corner: ("doc.on.doc", "Copy", { self.copy(request.text) }),
                     list: [.text("“\(request.words)”", isQuiet: false)] + request.steps.map { .text($0, icon: "arrow.turn.down.right") } + [end].compactMap { $0 })
    }

    private var allJobs: Sheet {
        let hint = "Say “work on”, the project and your wish. It goes on by itself until that is done, also while you are away"
        return Sheet(title: "Jobs", top: jobs.runners.isEmpty ? [.text(hint)] : [], list: jobs.runners.reversed().map { runner in
            let (icon, value) = Self.standing(of: runner.record)
            return .row(icon, runner.name, value: value, end: .page) { self.go(to: .job(runner.folder)) }
        })
    }

    private static func standing(of record: JobRunner.Record) -> (icon: String, value: String) {
        if record.pausedUntil != nil { return ("pause", "paused") }
        return switch record.job.state {
        case .planning: ("circle.dotted", "planning")
        case .working: ("circle.dotted", "\(record.job.passing) of \(record.job.checks.count)")
        case .done: ("checkmark", "done")
        case .stuck: ("exclamationmark", "stuck")
        case .stopped: ("stop", "stopped")
        }
    }

    private func sheet(of runner: JobRunner) -> Sheet {
        let job = runner.record.job
        var list: [Item] = [.text("“\(job.words)”", isQuiet: false)], bottom: [Item] = [.line]
        if let end = runner.record.pausedUntil { list.append(.text("Paused until \(end.formatted(.dateTime.weekday().hour().minute()))", icon: "pause")) }
        if case .stuck(let why) = job.state { list.append(.text(why, icon: "exclamationmark")) }
        if runner.record.isAway { list.append(.text("You are looking at its branch. The last commits come as soon as you switch to another one.")) }
        if !runner.doing.isEmpty { list.append(.text(runner.doing, icon: "circle.dotted")) }
        func add(_ title: String, _ items: [Item]) { if !items.isEmpty { list += [.heading(title)] + items } }
        add("What has to be true", job.checks.map { .text($0.claim, icon: $0.passes ? "checkmark" : $0.isGivenUp ? "minus" : "circle", isQuiet: !$0.passes) })
        add("What was assumed", job.assumed.map { .text($0) })
        add("What nobody could check", (job.unchecked ?? []).map { .text($0) })
        if runner.record.commits > 0 {
            if runner.isOver, runner.record.isIn != true {
                bottom.append(.row("square.and.arrow.down", "Put it in") { self.change { try? self.jobs.work(on: runner.name, "put it in") } })
            }
            bottom.append(.row("arrow.triangle.branch", "Copy the name of the branch") { self.copy(runner.record.branch) })
        }
        bottom.append(.row("folder", "Show in the Finder") { self.leave { NSWorkspace.shared.activateFileViewerSelecting([runner.record.project]) } })
        bottom.append(runner.isOver ? .row("trash", "Remove from the list") {
            self.back()
            self.jobs.remove(runner)
        } : .row("stop", "Stop") {
            Task {
                await runner.stop()
                self.change()
            }
        })
        return Sheet(title: runner.name, list: list, bottom: bottom)
    }

    private var models: Sheet {
        let groups = Dictionary(grouping: engines.all) { $0.kind == .claudePlan ? "Your Claude plan" : $0.isOnThisMac ? "On this Mac" : "With a key" }
        var sheet = Sheet(title: "Model", bottom: [.line])
        for name in ["Your Claude plan", "With a key", "On this Mac"] {
            guard let engines = groups[name] else { continue }
            if groups.count > 1 { sheet.list.append(.heading(name)) }
            sheet.list += engines.map { engine in
                .choice(engine.name, isChosen: engine == self.engines.chosen) { self.change { try? self.engines.choose(engine) } }
            }
        }
        for app in engines.idle { sheet.list.append(.text("\(app) runs, but none of its models can see pictures")) }
        // There can be many of them too.
        if !engines.providers.isEmpty { sheet.list.append(.heading("Keys")) }
        for id in engines.providers {
            let name = Provider.all.first { $0.id == id }?.name ?? id
            sheet.list.append(.row("key", name, value: "remove the key") { self.change { self.engines.removeKey(for: id) } })
        }
        if engines.chosen.kind != .claudePlan { sheet.bottom.append(.text("Looking things up in your notes, calendar and meetings needs Claude Code and a model of your Claude plan")) }
        if engines.chosen.kind == .server, !engines.chosen.isOnThisMac { sheet.bottom.append(sight) }
        if engines.all.contains(where: { $0.kind != .claudePlan && !$0.hasLocalAddress }) {
            sheet.bottom.append(.row("dollarsign.circle", "This month", value: engines.spending.standing) { self.change(self.engines.spending.nextCap) })
        }
        sheet.bottom.append(.row("brain", "For hard parts", value: engines.thinker.name, end: .page) { self.go(to: .thinkers) })
        sheet.bottom.append(.row("plus", "Add a model") { self.askForKey() })
        return sheet
    }

    private var voice: Sheet {
        let keeps = Recordings().isOn, answers = Mouth.isWanted
        var sheet = Sheet(title: "Voice", top: [.row("ear", "Listen for “Clear Dive”", end: .isOn(hearsItsName), act: switchItsName)])
        if hearsItsName { sheet.top.append(.row("speaker.wave.2", "Answer aloud when called", end: .isOn(answers)) { self.toggle(Mouth.setting, from: answers) }) }
        sheet.top += [
            .row("mic", "Microphone", value: InputDevice.standing, end: .page) { self.go(to: .microphone) },
            .line,
            .row("character.book.closed", "My words", value: "\(words.all.count)", isFigure: true, end: .page) { self.go(to: .words) },
            .row("waveform.badge.magnifyingglass", "Check how well it hears me") { self.leave(self.acts.checkVoice) },
            .row("record.circle", "Keep recordings for 3 days", end: .isOn(keeps)) {
                self.toggle(Recordings.setting, from: keeps)
                // Switching it off also deletes what is there.
                if keeps { Recordings().removeOld(before: .distantFuture) }
            },
        ]
        return sheet
    }

    private static let allLengths = [(30, "30 seconds"), (300, "5 minutes"), (1800, "30 minutes"), (0, "Always")]

    private var lengths: Sheet {
        let chosen = Listener.patience(in: defaults) ?? 0
        return Sheet(title: "Keep listening", top: [
            .text(chosen == 0 ? "Click the notch or say “stop listening” to end it. What is said near this Mac goes to Claude as text meanwhile"
                : "For so long after your last word. Click the notch or say “stop listening” to end it sooner"),
        ], list: Self.allLengths.map { seconds, name in
            .choice(name, isChosen: seconds == chosen) {
                self.change { self.defaults.set(seconds, forKey: Listener.length) }
                self.acts.stayOn()
            }
        })
    }

    /// What is chosen here counts from the next time the app listens.
    private var microphones: Sheet {
        let all = InputDevice.all, chosen = defaults.string(forKey: InputDevice.setting)
        func choice(_ name: String, value: String = "", _ uid: String?) -> Item {
            .choice(name, value: value, isChosen: uid == chosen) { self.change { self.defaults.set(uid, forKey: InputDevice.setting) } }
        }
        return Sheet(title: "Microphone", list: [choice("Automatic", value: InputDevice.pick(from: all, chosen: nil)?.short ?? "", nil)] + all.map { choice($0.short, value: $0.isDeaf ? "lid closed" : "", $0.uid) })
    }

    private var vocabulary: Sheet {
        let hint = "Names that it should write as you do. It learns one when you spell it, or put it right in a text that you have dictated"
        return Sheet(title: "My words", corner: ("square.and.pencil", "Edit as a text", { self.leave { edit(self.words.file) } }),
                     top: words.all.isEmpty ? [.text(hint)] : [], list: words.all.map { word in .fact(word) { self.change { self.words.forget(word) } } })
    }

    /// Nobody can see what a voice can do.
    private var phrases: Sheet {
        let groups = [
            ("At once, without AI", ["“Open Safari”, “next tab”, “left half”", "“Keep scrolling”, “faster”, “stop”", "“Click Sign in”", "“Show numbers”, then “seven”",
                                      "“Louder”, “pause the film”, “next song”", "“Dark mode”, “turn off the Wi-Fi”", "“Take a screenshot”, “lock the screen”", "“Focus on my essay”, “stop focusing”", "“That's all”"]),
            ("With AI", ["“Open the comments of the top story”", "“What does this page say about refunds?”", "“Read me question two”", "“What's the weather tomorrow?”", "“Reply that I am in, but an hour later”"]),
            ("About you", ["“Remind me tomorrow at nine to call Ana”", "“What's my next meeting?”, “join it”", "“What did I finish yesterday?”", "“Remember that my mails are short”"]),
            ("Your own words", ["“Dictate”, “scratch that”, “stop dictating”"]),
            ("While you are away", ["“Work on my website until the form sends a mail”", "“How is it going?”"]),
        ]
        return Sheet(title: "What you can say", list: groups.flatMap { [.heading($0)] + $1.map { .text($0, isQuiet: false) } })
    }

    private var facts: Sheet {
        let facts = about.facts, isShared = about.isShared, hint = "Say “remember” and what it is, such as “remember that my team is the hackathon crew”"
        return Sheet(title: "About me", corner: ("square.and.pencil", "Edit as a text", { self.leave { edit(self.about.file) } }),
                     top: [.row("terminal", "Claude Code knows it too", end: .isOn(isShared)) { self.change { isShared ? self.about.endSharing() : self.about.share() } }, .line]
                         + (facts.isEmpty ? [.text(hint)] : []),
                     list: facts.map { fact in .fact(fact) { self.change { self.about.forget(fact) } } })
    }
}

/// In a text editor, because it is a plain list that the person may change as they like.
@MainActor func edit(_ file: URL) {
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    if !FileManager.default.fileExists(atPath: file.path) { try? Data().write(to: file) }
    NSWorkspace.shared.open(file)
}

private extension InputDevice {
    /// Every one of them is a microphone.
    var short: String { name.replacing(" Microphone", with: "") }
    /// The one that listens now.
    static var standing: String { current.map { $0.isDeaf ? "the lid is closed" : $0.short } ?? "no microphone" }
}

private extension String {
    var inOneLine: String {
        let all = split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return all.hasSuffix(".") ? String(all.dropLast()) : all
    }
}
