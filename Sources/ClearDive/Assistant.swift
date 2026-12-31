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
        /// False while the person may still go on speaking.
        var isMeant = false

        init(words: String, pilot: Pilot) { (self.words, self.pilot) = (words, pilot) }
    }

    private let desk: any WorkingDesk
    private let names: () -> [String], work: () -> [String]
    private let source: () -> any DriverSource, adviser: () -> (any DriverSource)?, finder: () -> Finder?
    private let about: AboutMe, advice = Advice()
    private let tell: (NotchState, Duration?) -> Void
    private let log: WorkLog
    private let vocabulary: Words
    private var job: Job?
    private var relaxing: Task<Void, Never>?
    /// What the notch shows of the work while it goes on, so that it can come back after something else.
    private(set) var state: NotchState?
    /// What was heard last, what was understood, and what is being done for it.
    private var words = "", request = "", step = ""
    /// Everything that was said for the job, as it was understood.
    private var said: [String] = []
    /// What was asked for lately, and how it ended. "And the day after?" means nothing without it.
    private var earlier: [(time: Date, what: String)] = []

    /// `source` is asked for every request, so that a switch to another model counts from the next one on, and so is
    /// `adviser` and `finder`. `names` are those of the apps, and `work` is how the work stands that goes on by itself.
    init(desk: any WorkingDesk, log: WorkLog = WorkLog(), vocabulary: Words = Words(), names: @escaping () -> [String],
         work: @escaping () -> [String] = { [] }, source: @escaping () -> any DriverSource,
         adviser: @escaping () -> (any DriverSource)? = { nil }, finder: @escaping () -> Finder? = { nil }, about: AboutMe = AboutMe(),
         show: @escaping (NotchState, Duration?) -> Void) {
        (self.desk, self.log, self.vocabulary) = (desk, log, vocabulary)
        (self.names, self.work) = (names, work)
        (self.source, self.adviser, self.finder, self.about) = (source, adviser, finder, about)
        tell = show
    }

    var isWorking: Bool { job?.isMeant == true }
    /// Whether it cannot go on without an answer.
    var isAsking: Bool { if case .asking = state { isWorking } else { false } }

    private func show(_ new: NotchState, _ time: Duration?) {
        state = isWorking && time == nil && new != .listening ? new : nil
        tell(new, time)
    }

    /// Called when somebody starts to speak, so that nothing has to start up once the request is there.
    func getReady() {
        guard !isWorking else { return }
        let source = source()
        Task {
            await desk.getReady()
            await source.warmUp()
        }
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

    /// Starts on a request, or passes the words on to the work that is going on.
    func hear(_ heard: Heard) {
        // What was heard can be wrong, so the words are not shown before the model has made something of them.
        (words, request, step) = (heard.text, "", "")
        if let job, job.isMeant {
            job.words = heard.text
            said.append(heard.text)
            show(.working(request: "", step: ""), nil)
            return _ = Task {
                // It can have finished at this very moment.
                guard await !job.pilot.hear(heard.text, or: heard.second) else { return }
                end(job)
                hear(heard)
            }
        }
        let job = job ?? start(on: heard)
        (self.job, job.isMeant, said) = (job, true, [heard.text])
        show(.working(request: "", step: ""), nil)
        desk.begin()
        Task {
            // The correction has to come first, or the plan for the earlier words would be carried out.
            await correct(job, heard)
            await job.pilot.confirm()
        }
    }

    /// The person was not done after all. What was begun waits until `hear` has the rest.
    func hold() {
        guard let job, job.isMeant else { return }
        job.isMeant = false
        show(.listening, nil)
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
        (job, state) = (nil, nil)
        desk.end()
    }

    private func start(on heard: Heard) -> Job {
        let (events, tell) = AsyncStream<Pilot.Event>.makeStream(), adviser = adviser(), finder = finder()
        let ask: Pilot.Ask = { [advice] helper, question, picture in
            guard helper == .finder else { return try await advice.answer(question, picture, from: adviser) }
            guard let finder else { throw DriverError.missing("There is nobody who could look it up.") }
            let answer = try await finder.answer(question)
            return AsyncThrowingStream { $0.yield(answer); $0.finish() }
        }
        let background = Prompt.start(names: names() + vocabulary.all, work: work(), about: about.facts,
                                      earlier: earlier.filter { $0.time > .now - 3600 }.map(\.what))
        let job = Job(words: heard.text, pilot: Pilot(desk: desk, source: source(), background: background, ask: ask) { tell.yield($0) })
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
        (self.job, state) = (nil, nil)
        desk.end()
    }

    private func take(_ event: Pilot.Event, of job: Job) {
        guard self.job === job, job.isMeant else { return }
        log.write(event, for: words)
        switch event {
        case .looking, .heard, .steppedBack, .learned, .remembered: break
        // It had nothing to correct.
        default: if request.isEmpty { request = words }
        }
        switch event {
        case .looking: show(.working(request: request, step: step), nil)
        case .doing(let what, _), .saying(let what):
            step = what
            show(.working(request: request, step: step), nil)
        case .heard(let words):
            request = words
            said[said.count - 1] = words
            show(.working(request: request, step: step), nil)
        case .learned(let name): vocabulary.learn(name)
        case .remembered(let fact, let said): about.remember(fact, said: said)
        case .steppedBack: show(.steppedBack, nil)
        case .asking(let question, let answers): show(.asking(([question] + answers).joined(separator: " ")), nil)
        // People also talk to each other, and nobody wants to read that on their screen.
        case .ignored: show(.listening, nil)
        // An answer stays for as long as it takes to read.
        case .finished(let result):
            keep(result)
            show(.did(result.isEmpty ? "Done" : result), .seconds(1.5 + 0.06 * Double(result.count)))
        case .failed(let reason):
            keep("It went wrong: \(reason)")
            show(.trouble(reason), .seconds(6))
        }
    }

    private func keep(_ end: String) {
        let time = Date.now
        earlier = earlier.suffix(7) + [(time, "\(time.formatted(date: .omitted, time: .shortened)), \(said.joined(separator: ", then: ")) => \(end)")]
    }
}

/// Lets something that is made early call something that is made later.
@MainActor
final class Relay {
    var act: () -> Void = {}
}
