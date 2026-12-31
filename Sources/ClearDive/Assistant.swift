import DiveCore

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
        /// Whether it was meant already, and only waits because the person seemed to go on.
        var isHeld = false

        init(words: String, pilot: Pilot) { (self.words, self.pilot) = (words, pilot) }
    }

    private let desk: MacDesk
    private let names: () -> [String]
    private let source: () -> any DriverSource
    private let show: (NotchState, Duration?) -> Void
    private let log = WorkLog()
    private let vocabulary = Words()
    private var job: Job?
    private var relaxing: Task<Void, Never>?
    /// What was heard last, what was understood, and what is being done for it.
    private var words = "", request = "", step = ""

    /// `source` is asked for every request, so that a switch to another model counts from the next one on. `names` are
    /// those of the apps.
    init(desk: MacDesk, names: @escaping () -> [String], source: @escaping () -> any DriverSource,
         show: @escaping (NotchState, Duration?) -> Void) {
        self.desk = desk
        self.names = names
        self.source = source
        self.show = show
    }

    var isWorking: Bool { job?.isMeant == true }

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
        show(.working(request: "", step: ""), nil)
        if let job, job.isMeant { return _ = Task { await job.pilot.hear(heard.text, or: heard.second) } }
        let job = job ?? start(on: heard)
        (self.job, job.isMeant, job.isHeld) = (job, true, false)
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
        (job.isMeant, job.isHeld) = (false, true)
        show(.listening, nil)
        Task { await job.pilot.hold() }
    }

    /// The person was done after all, so what was begun goes on.
    func goOn() {
        guard let job, job.isHeld else { return }
        (job.isMeant, job.isHeld) = (true, false)
        show(.working(request: request, step: step), nil)
        Task { await job.pilot.confirm() }
    }

    private func correct(_ job: Job, _ heard: Heard) async {
        guard !SentenceReader.areSame(job.words, heard.text) else { return }
        job.words = heard.text
        await job.pilot.hear(heard.text, or: heard.second)
    }

    func stop() {
        job?.work?.cancel()
        if let job { end(job) }
    }

    private func start(on heard: Heard) -> Job {
        let (events, tell) = AsyncStream<Pilot.Event>.makeStream()
        let job = Job(words: heard.text, pilot: Pilot(desk: desk, source: source(), names: names() + vocabulary.all) { tell.yield($0) })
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
    }

    private func take(_ event: Pilot.Event, of job: Job) {
        guard self.job === job, job.isMeant else { return }
        log.write(event, for: words)
        switch event {
        case .looking, .heard, .steppedBack, .learned: break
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
            show(.working(request: request, step: step), nil)
        case .learned(let name): vocabulary.learn(name)
        case .steppedBack: show(.steppedBack, nil)
        case .asking(let question): show(.asking(question), nil)
        // People also talk to each other, and nobody wants to read that on their screen.
        case .ignored: show(.listening, nil)
        // An answer stays for as long as it takes to read.
        case .finished(let result): show(.did(result.isEmpty ? "Done" : result), .seconds(1.5 + 0.06 * Double(result.count)))
        case .failed(let reason): show(.trouble(reason), .seconds(6))
        }
    }
}

/// Lets something that is made early call something that is made later.
@MainActor
final class Relay {
    var act: () -> Void = {}
}
