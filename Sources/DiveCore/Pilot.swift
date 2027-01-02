import Foundation

/// Works on one request: shows the model the screen, carries out its steps, and looks again, until it is finished
/// or somebody says stop. The person can use the Mac meanwhile. They go first, and the work goes on from what is there.
public actor Pilot {
    public enum Event: Equatable, Sendable {
        /// Waits for the model. Counted from 1.
        case looking(Int)
        /// The request, corrected where it was misheard.
        case heard(String)
        /// One step, in words. A careful one is on show for a moment before it is carried out.
        case doing(String, careful: Bool)
        /// What the work is about: first all of it, and later the part it is at.
        case saying(String)
        /// The person has the Mac. `isAsked` when macOS has a question for them.
        case steppedBack(isAsked: Bool = false)
        /// How hard it is, as far as that is known by now.
        case judged(Level)
        /// With the likely answers.
        case asking(String, [String])
        /// A name to remember from now on.
        case learned(String)
        /// A fact about the person to remember, and everything that they said in this request.
        case remembered(String, said: String)
        /// What the person says from here on is text.
        case dictates
        /// What was heard was not meant for the computer.
        case ignored
        /// Many things have the name that the request calls, and only the person knows which one is meant.
        case several(String)
        case finished(String)
        case failed(String)
    }

    /// Why a plan ended before the request was finished.
    private enum Turn: Equatable { case look, person, question(String, [String]), hands(String), over }

    private let desk: any Desk
    private let source: any DriverSource
    /// Whoever writes the steps, and whether they know the background already.
    private var driver: (any Driver)?, isIntroduced = false
    /// Whether the last words name one thing in view. Nil until that is known.
    private var clear: Bool?
    /// What everybody has to know who works on the request: `Prompt.start`.
    private let background: String
    /// Puts a question to a helper, with a picture of the screen, and returns its answer while it is being written.
    public typealias Ask = @Sendable (Step.Helper, _ question: String, _ picture: Data?) async throws -> AsyncThrowingStream<String, Error>
    private let ask: Ask
    /// Finds what the person's notes say about some words. `isWide` for whoever has the time to read more, and to look into a file.
    public typealias Recall = @Sendable (_ words: String, _ isWide: Bool) async -> [String]
    private let recall: Recall
    /// How long a careful step is on show first, how long a look waits for notes, and how long the loop waits the first time that a
    /// model only wants to look again.
    private let notice: Duration, patience: Duration, pause: Duration
    private let tell: @Sendable (Event) -> Void
    /// False while the person may still go on speaking. Until then the model only thinks ahead.
    private var isMeant = true
    /// Whether the step that was done last has sent, paid or deleted something, and what stood there right before it.
    private var isSent = false, standing: [Control] = []
    /// Whether nothing has been done yet and the last words were the request itself, or a correction of it.
    private var isAtTheRequest = true
    private var isOver = false
    /// How often it has said too early that it was done, and whether something has to come to an end first.
    private var early = 0, isUnderway = false
    /// The question that waits for an answer, and how often the screen has changed during one for the hands without an end to it.
    private var question: Turn?, tries = 0, isHandled = false
    /// `longest` is how many looks one conversation has at most.
    private let team: Team, longest: Int
    private var level = Level.simple, planned: [String] = []
    /// What the strongest model has planned, and whether it is at it.
    private var plan: String?, planning: Task<Void, Never>?
    /// How many looks there were, after how many of them something was done, how many this conversation has had, and what it has noted for
    /// the next one.
    private var looks = 0, busy = 0, age = 0, notes: [String] = []
    /// Since when nothing of an answer has come, whether that is too long, and how many conversations in a row have broken off.
    private var silence: ContinuousClock.Instant?, isSilent = false, broken = 0
    /// Every step in words, those since the last look as they were written, and what was done where before.
    private var done: [String] = [], moves: [String] = [], rounds: [Round] = []
    /// How often it was told in a row that something is missing, how often in all, and how often a stronger model was asked because of trouble.
    private var refused = 0, refusals = 0, helped = 0, missed: [String] = []
    /// It went round in circles and was told so, and then it did it again.
    private var circled: Int?, isLast = false
    private struct Round { let scene: Scene, moves: [String], texts: [Control] }
    /// What the model has to be told with the next look.
    private var news: [Prompt.Event] = []
    /// Everything that the person has said, for the helpers.
    private var said: [String] = []
    /// Questions to helpers that have no answer yet, the answers since the last look, and the text that came with the newest.
    private var asked: [(question: Step, work: Task<Void, Never>, isWriting: Bool)] = [], answers: [Prompt.Event] = [], text: Answer.Text?
    /// All answers so far, because the next helper can need them.
    private var found: [(question: String, answer: Answer)] = []
    /// What is written on the page or in the document in front, and whether it goes along with the next look.
    private var page: (String, words: Int)?, isReading = false
    /// Said by the person since the last look.
    private var words: Prompt.Event?
    /// What is noted about it and not told yet, all that was told, and how many searches go on.
    private var noted: [String] = [], known: [String] = [], searches = 0
    /// The steps that are being carried out. New words cut them short.
    private var steps: Task<Turn, Error>?
    private var waiting: CheckedContinuation<Void, Never>?

    public init(desk: any Desk, source: any DriverSource, background: String = Prompt.start(names: []),
                notice: Duration = .milliseconds(600), patience: Duration = .milliseconds(150), pause: Duration = .seconds(1),
                team: Team = Team(), longest: Int = 80, ask: @escaping Ask = { _, _, _ in throw DriverError.missing("There is nobody to ask.") },
                recall: @escaping Recall = { _, _ in [] },
                tell: @escaping @Sendable (Event) -> Void) {
        (self.desk, self.source, self.background, self.team, self.longest) = (desk, source, background, team, longest)
        (self.notice, self.patience, self.pause, self.ask, self.recall, self.tell) = (notice, patience, pause, ask, recall, tell)
    }

    /// An answer to a question, or a new instruction while the work goes on. False when the work is over already.
    @discardableResult
    public func hear(_ words: String, or other: String? = nil) -> Bool {
        guard !isOver else { return false }
        self.words = .said(words, or: other)
        // It takes the place of what was heard of it so far, and the page was cut for that.
        if !isMeant { (_, page) = (said.popLast(), nil) }
        said.append(words)
        clear = nil
        lookUp(words)
        if isMeant { isAtTheRequest = false }
        steps?.cancel()
        wake()
        return true
    }

    /// Returns when the request is finished or given up. Cancelling the task that runs it stops everything.
    /// A request that is not certain yet can be corrected with `hear`, and nothing is done or said before `confirm`.
    public func run(_ request: String, or other: String? = nil, isMeant: Bool = true) async {
        self.isMeant = isMeant
        news = [.said(request, or: other)]
        said = [request]
        lookUp(request)
        defer {
            isOver = true
            planning?.cancel()
            for question in asked { question.work.cancel() }
        }
        defer { driver?.end() }
        do {
            // Whoever can do without a model must not use one up.
            if !ByName.isPossible(request) { driver = try await source.next() }
            try await work()
        } catch DeskError.stopped {
        } catch is CancellationError {
        } catch {
            // Nobody wants to hear about a guess that went wrong.
            guard (try? await waitUntilMeant()) != nil else { return }
            tell(.failed(error.localizedDescription))
        }
    }

    /// It happens while the screen is being read, so that nobody waits for it.
    private func lookUp(_ words: String) {
        searches += 1
        Task {
            noted += await recall(words, false)
            searches -= 1
        }
    }

    /// Whether these words name exactly one thing in view, so that nobody has to wait for more of them. That takes one look.
    public func isClear(_ words: String) async -> Bool {
        guard ByName.isPossible(words) else { return false }
        for _ in 0..<80 where !isOver {
            if let clear, SentenceReader.areSame(said.last ?? "", words) { return clear }
            try? await Task.sleep(for: .milliseconds(5), tolerance: .zero)
        }
        return false
    }

    /// The request is meant as it was heard last.
    public func confirm() { isMeant = true }

    /// There is more to come, so nothing else is done until `confirm`.
    public func hold() { isMeant = false }

    private func waitUntilMeant() async throws {
        while !isMeant { try await Task.sleep(for: .milliseconds(4), tolerance: .zero) }
    }

    private func work() async throws {
        var before: Scene?, idle = 0
        // Nothing sensible comes near this. It is there for a fault of our own.
        for number in 1...600 {
            try Task.checkCancellation()
            looks = number
            if busy == 5 { getReadyToCheck() }
            tell(.looking(number))
            if !standing.isEmpty { try await waitForTheServer() }
            let scene = try await see(), place = "In front: \(scene.title)"
            if done.last(where: { $0.hasPrefix("In front: ") }) != place { done.append(place) }
            if page == nil, isAtTheRequest, scene.picture != nil, WholeText.isNeeded(for: said.last ?? "") { isReading = true }
            if scene == before { sayThatNothingChanged() }
            if isReading { await read() }
            before = scene
            // The first search after a launch can take seconds. What comes too late goes along with the next look.
            let limit = ContinuousClock.now + patience
            while searches > 0, .now < limit, !(isAtTheRequest && ByName.isPossible(said.last ?? "")) {
                try await Task.sleep(for: .milliseconds(3), tolerance: .zero)
            }
            if let words {
                news.append(words)
                (idle, isLast) = (0, false)
            }
            words = nil
            if isAtTheRequest, let request = said.last, ByName.areSeveral(for: request, in: scene) {
                clear = false
                while !isMeant, words == nil { try await Task.sleep(for: .milliseconds(4), tolerance: .zero) }
                // Or there was more to come.
                if words == nil { return tell(.several(request)) }
                continue
            }
            var lines: [String] = []
            for line in noted where !known.contains(line) {
                lines.append(line)
                known.append(line)
            }
            noted = []
            if !lines.isEmpty { news.append(.noted(lines)) }
            news += answers + asked.compactMap { if case .consult(_, let question) = $0.question { .asked(question) } else { nil } }
            (answers, moves) = ([], [])
            let turn: Turn
            do {
                turn = try await follow(answer(to: scene), in: scene)
                broken = 0
            } catch DriverError.failed(let why) {
                // Nobody has to say it again only because a connection broke off in the middle of the work.
                guard number > 1, broken < 4 else { throw DriverError.failed(why) }
                broken += 1
                beginAgain()
                try await Task.sleep(for: pause * (1 << broken))
                continue
            }
            // Who only waits for a page has no long work.
            if !moves.isEmpty { busy += 1 }
            switch turn {
            case .look where isLast && words == nil:
                return tell(.failed("I kept coming back to the same place, so I stopped."))
            case .over:
                return
            case .look where isUnderway:
                isUnderway = false
                try await waitForTheEnd()
                idle = 0
            case .look where news.isEmpty && !asked.isEmpty && !isReading:
                // It has nothing left to do before the answer comes.
                tell(.doing(asked[0].isWriting ? Step.writing : asked[0].question.summary(in: scene), careful: false))
                await wait(orAnswer: true)
                idle = 0
            case .look where news.isEmpty && planning != nil && level == .severe:
                tell(.doing(Step.thinking, careful: false))
                await wait(orAnswer: true)
            case .look:
                if await goesRound(at: scene) { warn(at: scene) }
                let isStuck = answers.isEmpty && !isReading && !news.contains { if case .carriedOut = $0 { true } else { false } }
                idle = isStuck ? idle + 1 : 0
                guard idle < (level > .medium ? 10 : 7) else { return tell(.failed("I am not getting any further.")) }
                if idle == 6, level > .medium { getHelp("Nothing that it does changes anything here.", at: scene) }
                // Something may be loading, and whoever sees the same again knows no more than before. Half a minute in all, and some minutes for what is hard.
                if idle > 1, news.isEmpty { try await waitForChange(of: scene, upTo: pause * (1 << (idle - 2))) }
            case .person:
                await stepBack()
                news.append(.person)
            case .question(let words, let answers):
                question = .question(words, answers)
                tell(.asking(words, answers))
                await wait()
            case .hands(let what):
                question = .hands(what)
                tell(.asking(what, []))
                await waitForHands(since: scene)
            }
        }
        tell(.failed("This took too many steps, so I stopped."))
    }

    /// Looks out for something new without asking the model. The picture alone does not count, because something always turns in it
    /// while a page loads.
    private func waitForChange(of scene: Scene, upTo time: Duration) async throws {
        let start = ContinuousClock.now
        while .now < start + time {
            try await Task.sleep(for: min(.milliseconds(300), time / 4))
            guard words == nil, answers.isEmpty else { return }
            let now = try await see()
            guard (now.app, now.title) == (scene.app, scene.title), now.controls == scene.controls else { return }
        }
        news.append(.waited(Int((time / .seconds(1)).rounded())))
    }

    /// Something else is at work, such as a website that writes an answer. That is over once the screen has stood still for three
    /// seconds, or once only the picture still moves for twelve, as with an advertisement. It waits for a minute at most, and nobody
    /// has to ask a model meanwhile.
    private func waitForTheEnd() async throws {
        tell(.doing("Waiting until it is there", careful: false))
        let end = ContinuousClock.now + pause * 60
        var last = try await see(), moved = ContinuousClock.now, changed = moved
        while .now < min(end, moved + pause * 3, changed + pause * 12), words == nil {
            try await Task.sleep(for: pause / 2)
            let scene = try await see()
            if scene.title != last.title || scene.controls != last.controls { changed = .now }
            if scene != last { moved = .now }
            last = scene
        }
    }

    /// It can take its time with what was sent or paid, and the page may not say so. Whoever hears too early that nothing has happened
    /// does it again.
    private func waitForTheServer() async throws {
        let before = standing
        standing = []
        for _ in 0..<40 where words == nil {
            guard await desk.standing() == before else { return }
            try await Task.sleep(for: pause / 8)
        }
        if words == nil { news.append(.waited(Int((pause * 5 / .seconds(1)).rounded()))) }
    }

    private func answer(to scene: Scene) async throws -> AsyncThrowingStream<String, Error> {
        // After a stop nothing leaves this Mac any more.
        try Task.checkCancellation()
        let plan = isAtTheRequest ? said.last.flatMap { ByName.plan(for: $0, in: scene) } : nil
        clear = plan?.isClear ?? false
        if let plan { return AsyncThrowingStream { $0.yield(plan.steps); $0.finish() } }
        // New words belong into the plan, but "yes" does not.
        if question != nil, said.last!.words < 5, !planned.isEmpty { planned = said }
        // It takes longer than it looked.
        if busy > 8 { rise(to: .hard) }
        // Of what is only hard, more gets done with a plan only when it takes long.
        if level == .severe || busy > 8, planned != said {
            planned = said
            makePlan(at: scene)
        }
        handOver()
        if driver == nil { driver = try await source.next() }
        age += 1
        let message = (isIntroduced ? "" : background) + Prompt.look(at: scene, after: news)
        (isIntroduced, news) = (true, [])
        return driver!.look(message, picture: scene.picture?.jpeg)
    }

    // MARK: - What is hard, and what is long

    /// It only goes up. New words, or a higher level, take a new plan.
    private func rise(to new: Level) {
        guard new > level else { return }
        (level, planned) = (new, [])
        if level > .medium { getReadyToCheck() }
        tell(.judged(level))
    }

    /// The strongest model writes down the parts and how each is proven, while the work goes on. A new plan is made from the old one.
    private func makePlan(at scene: Scene) {
        // Who is asked for the whole text already knows the way too.
        guard let planner = team.advisers[level == .severe ? .xhigh : .high], level == .severe || !asked.contains(where: { $0.question.isSameHelper(as: .consult(.thinker(), "")) }) else { return }
        if level == .severe, plan == nil {
            news.append(.told("A mistake is expensive here. A stronger model is writing the plan. Until you have it, only open and read, and change nothing. That a page says it has saved something proves nothing: open it again and look."))
        }
        planning?.cancel()
        planning = Task { [said, page, known, plan, level] in
            let before = [("What was done so far?", done.joined(separator: "\n")), ("The plan so far?", plan ?? "")].filter { !$1.isEmpty }.map { ($0, Answer($1)) }
            let question = background + Prompt.question(Prompt.plan(isSevere: level == .severe), said: said, found: found + before, noted: known, text: page, at: scene)
            var text = ""
            if let driver = try? await planner.next() {
                do { for try await piece in driver.look(question, picture: scene.picture?.jpeg) { text += piece } } catch { text = "" }
                driver.end()
            }
            guard !Task.isCancelled else { return }
            planning = nil
            if !text.isEmpty { self.plan = text }
            answers.append(text.isEmpty ? .told("There is no plan. Go on without one.") : .plan(text))
            wake()
        }
    }

    private func getReadyToCheck() { Task { await team.judge?.warmUp() } }

    /// When nothing helps, the strongest model is asked before the work is given up.
    private func getHelp(_ trouble: String, at scene: Scene) {
        let question = "\(trouble) What is another way?", step = Step.consult(.thinker(.xhigh), question)
        guard helped < 2, team.advisers[.xhigh] != nil, !asked.contains(where: { $0.question.isSameHelper(as: step) }) else { return }
        (helped, level) = (helped + 1, max(level, .hard))
        consult(.thinker(.xhigh), question, step, at: scene)
    }

    /// An answer takes half as long again after 150 looks, and so another conversation goes on before that. The last one writes down first
    /// what has to be known.
    private func handOver() {
        guard age >= longest else { return }
        notes.isEmpty ? news.append(.told(Prompt.handOver)) : beginAgain()
    }

    /// The next look goes to somebody new, with all that is known.
    private func beginAgain() {
        driver?.end()
        news = [.takenOver(notes: notes, done: done.suffix(60))] + (plan.map { [.plan($0)] } ?? []) + found.suffix(3).map { .answered($0, $1) } + said.map { .said($0) }
            + news.filter { if case .said = $0 { false } else if case .plan = $0 { false } else { true } }
        (driver, isIntroduced, age, notes) = (nil, false, 0, [])
    }

    /// Whether it has done the same for the third time on a screen that looks the same. What is written there is compared only from the
    /// second time on, because reading it takes a moment.
    private func goesRound(at scene: Scene) async -> Bool {
        guard !moves.isEmpty else { return false }
        let same = rounds.filter { $0.moves == moves && $0.scene.looksLike(scene) }, texts = same.isEmpty ? [] : await desk.standing()
        rounds = rounds.suffix(40) + [Round(scene: scene, moves: moves, texts: texts)]
        return same.dropFirst().contains { $0.texts == texts }
    }

    private func warn(at scene: Scene) {
        let what = "Three times now you did this on a screen that looks the same: \(moves.joined(separator: "; ")). "
        // Much later it is about something else.
        isLast = circled.map { looks - $0 < 40 } ?? false
        (circled, rounds) = (looks, [])
        news.append(.told(what + (isLast ? "So this ends here. Write only done, with what is done and what is not."
            : "It does not work like that. Take another way. When something only takes its time, write nothing but look.")))
        if !isLast { getHelp(what, at: scene) }
    }

    /// What is missing in the eyes of somebody else. Nil when nothing is, or nobody says so in time. Short work is not checked.
    private func missing(at end: String) async throws -> String? {
        guard busy > 6 || level > .medium else { return nil }
        // How each part is proven only matters where a mistake is expensive.
        let parts = level == .severe ? plan : plan?.replacing(#/\|.*/#, with: "")
        let answer = await team.judge(Prompt.check(end, said: said, done: done, plan: parts, before: missed), within: pause * 3)
        try Task.checkCancellation()
        guard let answer, answer.lowercased().contains("missing:") else { return nil }
        missed.append(answer)
        // For the next time.
        getReadyToCheck()
        return "Somebody else has checked that. \(answer) Do it now, or bring into view that it is done, and say done as short as always. What was sent, paid or ordered is never done again."
    }

    /// Goes on by itself once the window or the page is another one, and stays so for a moment. What is typed into a field does not count.
    private func waitForHands(since scene: Scene) async {
        let names = Self.outline(scene.controls), now = Self.outline(await desk.standing())
        // They can have been quicker than the question.
        let before = now.filter(names.contains).count * 2 < names.count ? nil : now
        let watching = Task {
            var last: [String]?
            while true {
                try await Task.sleep(for: pause * (1 << min(tries, 5)))
                let now = Self.outline(await desk.standing())
                if now != before, now == last { break }
                last = now
            }
            try Task.checkCancellation()
            isHandled = true
            wake()
        }
        await wait()
        watching.cancel()
        guard isHandled, words == nil else { return isHandled = false }
        (isHandled, question, tries) = (false, nil, tries + 1)
        news.append(.told("The screen has changed, so they have probably done it. Go on from what is there."))
        tell(.saying("Going on"))
    }

    private static func outline(_ controls: [Control]) -> [String] { controls.filter { $0.kind != "text" }.map { "\($0.kind) \($0.name)" } }

    private func read() async {
        isReading = false
        var text: String?, why = "This app does not give its text away. Look at it instead, and scroll."
        do { text = try await desk.text() } catch { why = error.localizedDescription }
        guard let text, !text.isEmpty else { return news.append(.failed("read", why: why)) }
        page = (WholeText.excerpt(of: text, for: said.joined(separator: " ")), text.words)
        news.append(.text(page!.0, words: page!.words))
    }

    /// The person answers a question of macOS first, and nobody has to say the request again after that.
    private func see() async throws -> Scene {
        while true {
            do { return try await desk.see() } catch DeskError.person { await stepBack(isAsked: true) }
        }
    }

    private func stepBack(isAsked: Bool = false) async {
        tell(.steppedBack(isAsked: isAsked))
        await desk.waitForPerson()
    }

    /// Told that a click went through, a model clicks the same thing again and then takes it for done.
    private func sayThatNothingChanged() {
        guard !isSent, hasJustClicked, case .carriedOut(let line)? = news.last else { return }
        news[news.count - 1] = .failed(line, why: "Nothing changed on the screen.")
    }

    private var hasJustClicked: Bool {
        if case .carriedOut(let line)? = news.last { line.lowercased().hasPrefix("click") } else { false }
    }

    /// Carries out the steps until they end, or until the person says something new.
    private func follow(_ answer: AsyncThrowingStream<String, Error>, in scene: Scene) async throws -> Turn {
        let steps = Task { try await carryOut(answer, in: scene) }
        self.steps = steps
        // They came in the moment before there was anything to cut short.
        if words != nil { steps.cancel() }
        let watch = Task {
            while looks > 1 {
                try await Task.sleep(for: pause)
                guard let silence, .now - silence > pause * 60 else { continue }
                isSilent = true
                return steps.cancel()
            }
        }
        defer { (self.steps, silence, isSilent) = (nil, nil, false); watch.cancel() }
        do {
            return try await withTaskCancellationHandler { try await steps.value } onCancel: { steps.cancel() }
        } catch let error where error is CancellationError || error as? DeskError == .stopped {
            if isSilent, !Task.isCancelled { throw DriverError.failed("The answer broke off. Try again.") }
            guard words != nil, !Task.isCancelled else { throw error }
            return .look
        }
    }

    /// Reads the plan while it is being written, and carries out each step as soon as it is there.
    private func carryOut(_ answer: AsyncThrowingStream<String, Error>, in scene: Scene) async throws -> Turn {
        var reader = StepReader(), plan = Plan(scene: scene)
        silence = .now
        for try await piece in answer {
            silence = nil
            defer { silence = .now }
            for line in reader.read(piece) {
                if let turn = try await take(line, of: &plan) { return turn }
            }
            // A long text appears while it is being written. A short one is quicker in one go. A line break waits for what follows it,
            // because the next line can be indented.
            if let text = reader.typing.map({ $0.replacing(#/\n+$/#, with: "") }), !Self.isIndented(text), text.count >= (plan.typed == 0 ? 40 : plan.typed + 12), plan.careful == nil {
                try await waitUntilMeant()
                let part = Step.type(String(text.dropFirst(plan.typed)))
                if let turn = try await act(part, as: "type \"\(text)", in: plan.scene) { return turn }
                plan.typed = text.count
            }
        }
        silence = nil
        // An answer that was cut off ends like a complete one, and its last line may be half a line.
        try Task.checkCancellation()
        for line in reader.finish() {
            if let turn = try await take(line, of: &plan) { return turn }
        }
        if let talk = plan.talk { news.append(.unreadable(talk)) }
        return .look
    }

    private struct Plan {
        let scene: Scene
        /// What the next step does that cannot be undone, in words.
        var careful: String?
        /// How much of the text in the line that is being written has been typed already.
        var typed = 0
        /// What it has said instead of a step, until there is one.
        var talk: String?, isEmpty = true
        /// Something was opened and has come to the front, so the numbers and places in the scene count no more.
        var isOutdated = false
    }

    /// Nil while the plan goes on.
    private func take(_ line: StepReader.Line, of plan: inout Plan) async throws -> Turn? {
        try await waitUntilMeant()
        try Task.checkCancellation()
        guard let step = line.step else {
            // Some models say first what they are about to do.
            if line.isTalk {
                if plan.isEmpty { plan.talk = plan.talk ?? line.text }
                return nil
            }
            // The steps after it may rely on it.
            news.append(.unreadable(line.text))
            return .look
        }
        (plan.talk, plan.isEmpty) = (nil, false)
        // All that is wanted of it now is an honest end.
        if isLast { if case .done(let text) = step { return end(with: .failed(text)) } else { return nil } }
        if step != .ignore { question = nil }
        switch step {
        // Two cities can be compared, and those answers are there at once.
        case .consult(let helper, _) where helper != .almanac && asked.contains { $0.question.isSameHelper(as: step) }:
            news.append(.failed(line.text, why: "One question at a time, and the first answer is still on its way. Write look, and you get it."))
            return .look
        case .consult(let helper, let question):
            tell(.doing(step.summary(in: plan.scene), careful: false))
            consult(helper, question, step, at: plan.scene)
        case .paste where text == nil, .save where text == nil:
            news.append(.failed(line.text, why: asked.isEmpty ? "No answer has brought a text." : "The answer is still on its way. Write look, and you get it."))
            return .look
        case .look: return .look
        case .read:
            tell(.doing(step.summary(in: plan.scene), careful: false))
            isReading = true
            moves.append(line.text)
            return .look
        case .careful(let what): plan.careful = what
        case .say(let text): tell(.saying(text))
        case .heard(let request): tell(.heard(request))
        case .learn(let name): tell(.learned(name))
        case .remember(let fact): tell(.remembered(fact, said: said.joined(separator: " ")))
        case .dictate: tell(.dictates)
        case .level(let level): rise(to: level)
        case .note(let text): notes.append(text)
        case .hands(let what): return .hands(what)
        case .ask(let question, let answers): return .question(question, answers)
        case .done(let text):
            // The model expects its last click to work, but some links are dead.
            let hasReacted = hasJustClicked ? await desk.hasReacted() : true
            // Somebody can have said something new meanwhile, and that must not get lost.
            try Task.checkCancellation()
            if !hasReacted {
                sayThatNothingChanged()
                return .look
            }
            // Twice at most, because what it waits for can take hours, or never come.
            let early = Early(text, for: said.last ?? "")
            if self.early < 2, let early, early != .left {
                self.early += 1
                isUnderway = early == .begun
                news.append(.failed(line.text, why: early.rawValue))
                return .look
            }
            // Nobody can confirm what was just sent when the page does not, and whoever has to might send it again.
            let isLeft = early == .left && !(isSent && text.contains("confirmed"))
            if refused < 3, refusals < 12, let why = isLeft ? early?.rawValue : try await missing(at: text) {
                (refused, refusals) = (refused + 1, refusals + 1)
                news.append(.failed(line.text, why: why))
                if refused == 2 { getHelp("It said \"\(text)\", and it was told: \(why)", at: plan.scene) }
                return .look
            }
            return end(with: .finished(text))
        // In the middle of the work it means the words that were heard then, and the work goes on.
        case .ignore where !isAtTheRequest:
            // Somebody else was spoken to, so the question still stands.
            if let question { return question }
            news.append(.notForYou)
            return .look
        case .ignore: return end(with: .ignored)
        default:
            guard !plan.isOutdated || !step.hasTarget else {
                news.append(.failed(line.text, why: "Something else is in front now."))
                return .look
            }
            let step = switch step {
            case .paste: Step.paste(text)
            case .save(let name, _): Step.save(name, text)
            default: step
            }
            let summary = step.summary(in: plan.scene)
            let isCareful = plan.careful != nil
            if isCareful, level == .severe, self.plan == nil, planning != nil || planned.isEmpty && team.advisers[.xhigh] != nil {
                tell(.doing(Step.thinking, careful: false))
                await wait(forPlan: true)
                try Task.checkCancellation()
                news.append(.failed(line.text, why: "The plan comes first. Do this when you have it, and it fits."))
                return .look
            }
            tell(.doing(plan.careful.flatMap { $0.isEmpty ? nil : $0 } ?? summary, careful: isCareful))
            var before: [Control] = []
            if isCareful {
                async let now = step.isClick ? desk.standing() : []
                try await desk.giveNotice(of: step, in: plan.scene, for: notice)
                // Whoever goes on speaking meanwhile may be about to change it.
                try await waitUntilMeant()
                before = await now
            }
            plan.careful = nil
            moves.append(line.text)
            var parts = [step]
            if case .type(let text) = step {
                let rest = String(text.dropFirst(plan.typed)), body = rest.replacing(#/\n+$/#, with: "")
                // An editor for code indents by itself after each Return, and then every line would be indented twice.
                parts = Self.isIndented(text) ? [.paste(Answer.Text(body)), .type(String(rest.dropFirst(body.count)))] : [.type(rest)]
                if !text.isEmpty { parts.removeAll { $0 == .type("") || $0 == .paste(Answer.Text("")) } }
            }
            plan.typed = 0
            for part in parts { if let turn = try await act(part, as: line.text, in: plan.scene) { return turn } }
            (isSent, standing) = (isCareful, before)
            news.append(.carriedOut(line.text))
            done.append(Prompt.withoutSecrets(summary))
            // Whoever only looks around gets no further with it.
            if step.changes { (refused, tries) = (0, 0) }
            switch step { case .open, .save: plan.isOutdated = true; default: break }
        }
        return nil
    }

    /// Whatever is said from here on is a new request.
    private func end(with event: Event) -> Turn {
        isOver = true
        tell(event)
        return .over
    }

    /// With a Tab after a word it is a table, and the first cell of a row can be empty.
    private static func isIndented(_ text: String) -> Bool { (text.contains("\n ") || text.contains("\n\t")) && !text.contains(#/\S\t/#) }

    /// Nil when it went well. Otherwise the plan ends, and `line` is what the model hears of it.
    private func act(_ step: Step, as line: String, in scene: Scene) async throws -> Turn? {
        do {
            isAtTheRequest = false
            try await desk.carryOut(step, in: scene)
            return nil
        } catch DeskError.person {
            return .person
        } catch DeskError.changed(let why), DeskError.refused(let why) {
            news.append(.failed(line, why: why))
            return .look
        }
    }

    /// The answer comes with the next look after it has arrived. Meanwhile the work goes on.
    private func consult(_ helper: Step.Helper, _ question: String, _ step: Step, at scene: Scene) {
        let helper = if case .thinker(let effort) = helper { Step.Helper.thinker(max(effort, Effort(for: question, at: level))) } else { helper }
        asked.append((step, Task { [said, found, page, known] in
            var written = "", answer: Answer
            do {
                let noted = helper == .finder ? await recall("\(question) \(said.joined(separator: " "))", true) : known
                // That is a question to a website, which may not learn anything else.
                let message = helper == .almanac ? question : background + Prompt.question(question, said: said, found: found, noted: noted, text: page, at: scene)
                for try await piece in try await ask(helper, message, helper.sees ? scene.picture?.jpeg : nil) {
                    let hadText = written.contains("\n<<<")
                    written += piece
                    guard !hadText, let mark = written.range(of: "\n<<<") else { continue }
                    // The way to go comes first, and a long text takes a while. So the hands can begin.
                    arrived(Answer(beginning: written[..<mark.lowerBound]), to: question)
                    if let i = asked.firstIndex(where: { $0.question == step }) { asked[i].isWriting = true }
                    tell(.doing(Step.writing, careful: false))
                }
                answer = Answer(written)
            } catch {
                answer = Answer("There is none. \(error.localizedDescription) Go on without it.")
            }
            guard !Task.isCancelled else { return }
            asked.removeAll { $0.question == step }
            text = answer.text ?? text
            self.found.append((question, answer))
            arrived(answer, to: question)
        }, false))
    }

    private func arrived(_ answer: Answer, to question: String) {
        answers.append(.answered(question, answer))
        wake()
    }

    /// Until the person says something, or, with `orAnswer`, a helper does. Who compares the weather in two cities needs both answers,
    /// and the second one is there a moment after the first.
    private func wait(orAnswer: Bool = false, forPlan: Bool = false) async {
        while words == nil, !isHandled, !(forPlan && (plan != nil || planning == nil)), !(orAnswer && !answers.isEmpty && !asked.contains { $0.question.isSameHelper(as: .consult(.almanac, "")) }), !Task.isCancelled {
            await withTaskCancellationHandler {
                await withCheckedContinuation { waiting = $0 }
            } onCancel: {
                Task { await self.wake() }
            }
        }
    }

    private func wake() {
        waiting?.resume()
        waiting = nil
    }
}

private extension Step {
    func isSameHelper(as other: Step) -> Bool {
        if case .consult(let mine, _) = self, case .consult(let theirs, _) = other { mine == theirs || mine.sees && theirs.sees } else { false }
    }

    /// Whether it clicks something that has a name.
    var isClick: Bool {
        switch self {
        case .click(.control, _, _, _), .choose: true
        default: false
        }
    }

    /// Whether something may be different after it, and not only in another place.
    var changes: Bool {
        switch self {
        case .scroll, .window: false
        default: true
        }
    }

    /// Whether it means something in the picture or in the list of controls.
    var hasTarget: Bool {
        switch self {
        case .click, .drag, .scroll(_, _, .some): true
        default: false
        }
    }
}
