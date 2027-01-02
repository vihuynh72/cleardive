import DiveCore
import Foundation

/// A desk that gets ready before a request, and tidies up after it.
@MainActor
protocol WorkingDesk: Desk {
    func getReady() async
    func begin()
    func end()
}

/// Hands what is not a known command to a model, and tells the notch how it goes.
@MainActor
final class Assistant {
    /// One request, from the first guess at it to its end.
    private final class Job {
        var words: String
        let pilot: Pilot
        var work: Task<Void, Never>?
        /// What the notch says about it. Nil while the person may still go on speaking, because then nothing is shown or done.
        var commentary: Commentary?

        init(words: String, pilot: Pilot) { (self.words, self.pilot) = (words, pilot) }
    }

    private let desk: any WorkingDesk
    private let names: () -> [String], work: () -> [String], model: () -> String, tip: () -> String, status: () -> String
    private let source: () -> any DriverSource, adviser: () -> (any DriverSource)?, team: () -> Team, finder: () -> Finder?, agenda: () -> Agenda?
    private let about: AboutMe, advice = Advice(), recall: Recall?, mayKnow: () -> Bool
    private let show: (NotchState) -> Void
    private let log: WorkLog
    private let vocabulary: Words
    private var job: Job?
    /// Whether the person dictates a text, and has called the model in between.
    var isDictating = { false }
    /// How many sentences in a row were not meant for the computer.
    var ignored = 0
    /// Called whenever a request is over, however it ended.
    var onEnd = {}
    /// The caret is where the person wants to dictate, once the request is over.
    var onDictate = {}
    /// Many things have the name that this request calls.
    var onSeveral: (String) -> Void = { _ in }
    private var relaxing: Task<Void, Never>?, changing: Task<Void, Error>?
    /// Everything that was said for the job, as it was understood.
    private(set) var said: [String] = []
    /// What was asked for lately, and how it ended. "And the day after?" means nothing without it.
    private var earlier: [(time: Date, what: String, end: String)] = []

    /// `source` is asked for every request, so that a switch to another model counts from the next one on, and so are its name in
    /// `model`, `adviser`, `team`, `finder` and `agenda`. `names` are those of the apps, `status` is how this Mac is doing, and `work` how the work stands
    /// that goes on by itself.
    /// `tip` stands below the title of a request until there is more to say. Notes and earlier answers can say more than the screen,
    /// so `mayKnow` is false for a model that may not see that.
    init(desk: any WorkingDesk, log: WorkLog = WorkLog(), vocabulary: Words = Words(), names: @escaping () -> [String],
         work: @escaping () -> [String] = { [] }, status: @escaping () -> String = { "" }, model: @escaping () -> String = { "" }, tip: @escaping () -> String = { "" },
         source: @escaping () -> any DriverSource, adviser: @escaping () -> (any DriverSource)? = { nil }, team: @escaping () -> Team = { Team() },
         finder: @escaping () -> Finder? = { nil }, agenda: @escaping () -> Agenda? = { nil }, about: AboutMe = AboutMe(),
         recall: Recall? = nil, mayKnow: @escaping () -> Bool = { true }, show: @escaping (NotchState) -> Void) {
        (self.desk, self.log, self.vocabulary) = (desk, log, vocabulary)
        (self.names, self.work, self.status, self.model, self.tip) = (names, work, status, model, tip)
        (self.source, self.adviser, self.team, self.finder, self.agenda, self.about, self.show) = (source, adviser, team, finder, agenda, about, show)
        (self.recall, self.mayKnow) = (recall, mayKnow)
    }

    var isWorking: Bool { job?.commentary != nil }
    /// Whether it cannot go on without an answer.
    var isAsking: Bool { if case .asking = state { true } else { false } }
    /// What the notch shows of the work while it goes on, so that it can come back after something else.
    var state: NotchState? { job?.commentary?.state(at: Date.timeIntervalSinceReferenceDate) }
    /// How long the work goes on already, in seconds.
    var elapsed: Double? { job?.commentary?.elapsed(at: Date.timeIntervalSinceReferenceDate) }

    /// Some of what it says changes by itself after a while.
    private func tell() {
        changing?.cancel()
        guard let commentary = job?.commentary, let state else { return }
        show(state)
        let now = Date.timeIntervalSinceReferenceDate
        guard let next = commentary.change(after: now) else { return }
        changing = Task {
            try await Task.sleep(for: .seconds(next - now))
            tell()
        }
    }

    /// Called when somebody starts to speak, so that nothing has to start up once the request is there.
    func getReady() {
        guard !isWorking else { return }
        let source = source()
        Task {
            await desk.getReady()
            await source.warmUp()
        }
        Task { [recall] in await recall?.refresh() }
        Task { [agenda = agenda()] in await agenda?.refresh() }
        // Nobody needs to watch the screen when no request follows.
        relaxing?.cancel()
        relaxing = Task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled, job == nil { desk.end() }
        }
    }

    /// Lets the model think about words that may not be all yet. Nothing is shown or done before `hear` confirms them.
    func guess(_ heard: Heard) {
        guard !isWorking else { return }
        guard let job else { return job = start(on: heard) }
        Task { await correct(job, heard) }
    }

    /// Whether what was guessed last can be done at once, because it names one thing on the screen.
    func isClear(_ words: String) async -> Bool {
        guard !isWorking, let job else { return false }
        return await job.pilot.isClear(words)
    }

    /// Starts on a request, or passes the words on to the work that is going on.
    func hear(_ heard: Heard) {
        let now = Date.timeIntervalSinceReferenceDate
        if let job, job.commentary != nil {
            job.words = heard.text
            said.append(heard.text)
            job.commentary?.hear(heard.text, at: now)
            tell()
            return _ = Task {
                // It can have finished at this very moment.
                guard await !job.pilot.hear(heard.text, or: heard.second) else { return }
                end(job)
                hear(heard)
            }
        }
        let job = job ?? start(on: heard)
        (self.job, job.commentary, said) = (job, Commentary(heard.text, at: now, model: model(), tip: tip()), [heard.text])
        tell()
        desk.begin()
        Task {
            // The correction has to come first, or the plan for the earlier words would be carried out.
            await correct(job, heard)
            await job.pilot.confirm()
        }
    }

    /// The person was not done after all. What was begun waits until `hear` has the rest.
    func hold() {
        guard let job, isWorking else { return }
        job.commentary = nil
        show(.listening())
        Task { await job.pilot.hold() }
    }

    private func correct(_ job: Job, _ heard: Heard) async {
        guard !SentenceReader.areSame(job.words, heard.text) else { return }
        job.words = heard.text
        await job.pilot.hear(heard.text, or: heard.second)
    }

    func stop() {
        relaxing?.cancel()
        if isWorking { keep("The person stopped it.") }
        job?.work?.cancel()
        job = nil
        desk.end()
    }

    /// Work has begun that goes on by itself.
    func handOver() { job?.commentary?.handsOver = true }

    private func start(on heard: Heard) -> Job {
        let (events, tell) = AsyncStream<Pilot.Event>.makeStream(), adviser = adviser(), team = team(), finder = finder()
        let ask: Pilot.Ask = { [advice] helper, question, picture in
            if helper == .thinker { return try await advice.answer(question, picture, from: adviser) }
            guard helper == .almanac || finder != nil else { throw DriverError.missing("There is nobody who could look it up.") }
            let answer = try await helper == .almanac ? Almanac().answer(question) : finder!.answer(question)
            return AsyncThrowingStream { $0.yield(answer); $0.finish() }
        }
        // The person can have changed the page by hand.
        if about.isShared { about.share() }
        let background = Prompt.start(names: names() + vocabulary.all, work: work(), about: about.facts,
                                      earlier: earlier.filter { $0.time > .now - 3600 }.map { mayKnow() ? "\($0.what) => \($0.end)" : $0.what },
                                      mac: status(), isDictating: isDictating())
        let recall: Pilot.Recall = { [recall = mayKnow() ? recall : nil, agenda = agenda()] words, isWide in
            async let days = agenda?.lines(about: words, isWide: isWide) ?? [], reminders = agenda == nil ? [] : Reminders.own.lines(about: words)
            return await days + reminders + (recall?.passages(about: words, most: isWide ? 24 : 8, isSure: !isWide) ?? [])
        }
        let job = Job(words: heard.text, pilot: Pilot(desk: desk, source: source(), background: background, team: team, ask: ask, recall: recall) { tell.yield($0) })
        job.work = Task {
            let showing = Task { for await event in events { take(event, of: job) } }
            await job.pilot.run(heard.text, or: heard.second, isMeant: false)
            tell.finish()
            await showing.value
            end(job)
        }
        return job
    }

    /// A stop ends the job at once, although its work may take a moment to notice.
    private func end(_ job: Job) {
        guard self.job === job else { return }
        self.job = nil
        desk.end()
        onEnd()
    }

    /// With its last event the job is over. It takes a moment until its work comes back, and whatever the person does meanwhile
    /// belongs to the next request.
    private func take(_ event: Pilot.Event, of job: Job) {
        guard self.job === job, isWorking else { return }
        log.write(event, for: job.words)
        job.commentary?.take(event, at: Date.timeIntervalSinceReferenceDate)
        switch event {
        case .heard(let words):
            said[said.count - 1] = words
            tell()
        case .learned(let name): vocabulary.learn(name)
        case .remembered(let fact, let said): about.remember(fact, said: said)
        case .dictates: onDictate()
        case .several(let request):
            job.commentary = nil
            onSeveral(request)
            end(job)
        // People also talk to each other, and nobody wants to read that on their screen.
        case .ignored:
            ignored += 1
            job.commentary = nil
            show(.listening())
            end(job)
        case .finished(let result):
            ignored = 0
            keep(result)
            tell()
            end(job)
        case .failed(let reason):
            keep("It went wrong: \(reason)")
            tell()
            end(job)
        default: tell()
        }
    }

    private func keep(_ end: String) {
        let time = Date.now
        earlier = earlier.suffix(7) + [(time, "\(time.formatted(date: .omitted, time: .shortened)), \(said.joined(separator: ", then: "))", end)]
    }
}

/// Lets something that is made early call something that is made later.
@MainActor
final class Relay {
    var act: () -> Void = {}
}
