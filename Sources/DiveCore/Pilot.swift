import Foundation

/// Works on one request: shows the model the screen, carries out its steps, and looks again, until it is finished
/// or somebody says stop. The person can use the Mac meanwhile. They go first, and the work goes on from what is there.
public actor Pilot {
    public enum Event: Equatable, Sendable {
        /// Waits for the model. Counted from 1.
        case looking(Int)
        /// The request, corrected where it was misheard.
        case heard(String)
        /// In words. A careful step is on show for a moment before it is carried out.
        case doing(String, careful: Bool)
        case saying(String)
        /// The person has the Mac.
        case steppedBack
        case asking(String)
        /// A name to remember from now on.
        case learned(String)
        /// What was heard was not meant for the computer.
        case ignored
        case finished(String)
        case failed(String)
    }

    /// Why a plan ended before the request was finished.
    private enum Turn: Equatable { case look, person, question(String), over }

    private let desk: any Desk
    private let source: any DriverSource
    /// Those that the person uses, so that a misheard one is understood.
    private let names: [String]
    /// How the work stands that goes on by itself.
    private let work: [String]
    /// How long a careful step is on show first.
    private let notice: Duration
    private let tell: @Sendable (Event) -> Void
    /// False while the person may still go on speaking. Until then the model only thinks ahead.
    private var isMeant = true
    /// Whether nothing has been done yet and the last words were the request itself, or a correction of it.
    private var isAtTheRequest = true
    private var isOver = false
    /// The question that waits for an answer.
    private var question: String?
    /// What the model has to be told with the next look.
    private var news: [Prompt.Event] = []
    /// Said by the person since the last look.
    private var words: Prompt.Event?
    /// The plan that is being carried out. New words cut it short.
    private var plan: Task<Turn, Error>?
    private var waiting: CheckedContinuation<Void, Never>?

    public init(desk: any Desk, source: any DriverSource, names: [String] = [], work: [String] = [], notice: Duration = .milliseconds(600),
                tell: @escaping @Sendable (Event) -> Void) {
        (self.desk, self.source, self.names, self.work, self.notice, self.tell) = (desk, source, names, work, notice, tell)
    }

    /// An answer to a question, or a new instruction while the work goes on. False when the work is over already.
    @discardableResult
    public func hear(_ words: String, or other: String? = nil) -> Bool {
        guard !isOver else { return false }
        self.words = .said(words, or: other)
        if isMeant { isAtTheRequest = false }
        plan?.cancel()
        wake()
        return true
    }

    /// Returns when the request is finished or given up. Cancelling the task that runs it stops everything.
    /// A request that is not certain yet can be corrected with `hear`, and nothing is done or said before `confirm`.
    public func run(_ request: String, or other: String? = nil, isMeant: Bool = true) async {
        self.isMeant = isMeant
        news = [.said(request, or: other)]
        defer { isOver = true }
        do {
            let driver = try await source.next()
            defer { driver.end() }
            try await work(with: driver)
        } catch DeskError.stopped {
        } catch is CancellationError {
        } catch {
            // Nobody wants to hear about a guess that went wrong.
            guard (try? await waitUntilMeant()) != nil else { return }
            tell(.failed(error.localizedDescription))
        }
    }

    /// The request is meant as it was heard last.
    public func confirm() { isMeant = true }

    /// There is more to come, so nothing else is done until `confirm`.
    public func hold() { isMeant = false }

    private func waitUntilMeant() async throws {
        while !isMeant { try await Task.sleep(for: .milliseconds(4), tolerance: .zero) }
    }

    private func work(with driver: any Driver) async throws {
        var before: Scene?, idle = 0
        // Far more than any sensible request needs. It keeps a model that goes round in circles from going on for ever.
        for number in 1...60 {
            try Task.checkCancellation()
            tell(.looking(number))
            let scene = try await desk.see()
            if scene == before { sayThatNothingChanged() }
            before = scene
            if let words {
                news.append(words)
                idle = 0
            }
            words = nil
            let message = (number == 1 ? Prompt.start(names: names, work: work) : "") + Prompt.look(at: scene, after: news)
            news = []
            switch try await follow(driver.look(message, picture: scene.picture?.jpeg), in: scene) {
            case .over:
                return
            case .look:
                let isStuck = !news.contains { if case .carriedOut = $0 { true } else { false } }
                idle = isStuck ? idle + 1 : 0
                guard idle < 4 else { return tell(.failed("I am not getting any further.")) }
            case .person:
                tell(.steppedBack)
                await desk.waitForPerson()
                news.append(.person)
            case .question(let question):
                self.question = question
                tell(.asking(question))
                await waitForWords()
            }
        }
        tell(.failed("This took too many steps, so I stopped."))
    }

    /// Told that a click went through, a model clicks the same thing again and then takes it for done.
    private func sayThatNothingChanged() {
        guard hasJustClicked, case .carriedOut(let line)? = news.last else { return }
        news[news.count - 1] = .failed(line, why: "Nothing changed on the screen.")
    }

    private var hasJustClicked: Bool {
        if case .carriedOut(let line)? = news.last { line.lowercased().hasPrefix("click") } else { false }
    }

    /// Carries out a plan until it ends, or until the person says something new.
    private func follow(_ answer: AsyncThrowingStream<String, Error>, in scene: Scene) async throws -> Turn {
        let plan = Task { try await carryOut(answer, in: scene) }
        self.plan = plan
        defer { self.plan = nil }
        do {
            return try await withTaskCancellationHandler { try await plan.value } onCancel: { plan.cancel() }
        } catch let error where error is CancellationError || error as? DeskError == .stopped {
            guard words != nil, !Task.isCancelled else { throw error }
            return .look
        }
    }

    /// Reads the plan while it is being written, and carries out each step as soon as it is there.
    private func carryOut(_ answer: AsyncThrowingStream<String, Error>, in scene: Scene) async throws -> Turn {
        var reader = StepReader(), plan = Plan(scene: scene)
        for try await piece in answer {
            for line in reader.read(piece) {
                if let turn = try await take(line, of: &plan) { return turn }
            }
        }
        // An answer that was cut off ends like a complete one, and its last line may be half a line.
        try Task.checkCancellation()
        for line in reader.finish() {
            if let turn = try await take(line, of: &plan) { return turn }
        }
        return .look
    }

    private struct Plan {
        let scene: Scene
        var isCareful = false
        /// Something was opened and has come to the front, so the numbers and places in the scene count no more.
        var isOutdated = false
    }

    /// Nil while the plan goes on.
    private func take(_ line: StepReader.Line, of plan: inout Plan) async throws -> Turn? {
        try await waitUntilMeant()
        try Task.checkCancellation()
        guard let step = line.step else {
            // The steps after it may rely on it.
            news.append(.unreadable(line.text))
            return .look
        }
        if step != .ignore { question = nil }
        switch step {
        case .look: return .look
        case .careful: plan.isCareful = true
        case .say(let text): tell(.saying(text))
        case .heard(let request): tell(.heard(request))
        case .learn(let name): tell(.learned(name))
        case .ask(let question): return .question(question)
        case .done(let text):
            // The model expects its last click to work, but some links are dead.
            if hasJustClicked, await !desk.hasReacted() {
                sayThatNothingChanged()
                return .look
            }
            tell(.finished(text))
            return .over
        // In the middle of the work it means the words that were heard then, and the work goes on.
        case .ignore where !isAtTheRequest:
            // Somebody else was spoken to, so the question still stands.
            if let question { return .question(question) }
            news.append(.notForYou)
            return .look
        case .ignore: tell(.ignored); return .over
        default:
            guard !plan.isOutdated || !step.hasTarget else {
                news.append(.failed(line.text, why: "Something else is in front now."))
                return .look
            }
            tell(.doing(step.summary(in: plan.scene), careful: plan.isCareful))
            if plan.isCareful {
                try await Task.sleep(for: notice)
                // Whoever goes on speaking meanwhile may be about to change it.
                try await waitUntilMeant()
            }
            plan.isCareful = false
            do {
                isAtTheRequest = false
                try await desk.carryOut(step, in: plan.scene)
                news.append(.carriedOut(line.text))
                if case .open = step { plan.isOutdated = true }
            } catch DeskError.person {
                return .person
            } catch DeskError.changed(let why), DeskError.refused(let why) {
                news.append(.failed(line.text, why: why))
                return .look
            }
        }
        return nil
    }

    private func waitForWords() async {
        guard words == nil, !Task.isCancelled else { return }
        await withTaskCancellationHandler {
            await withCheckedContinuation { waiting = $0 }
        } onCancel: {
            Task { await self.wake() }
        }
    }

    private func wake() {
        waiting?.resume()
        waiting = nil
    }
}

private extension Step {
    /// Whether it means something in the picture or in the list of controls.
    var hasTarget: Bool {
        switch self {
        case .click, .drag, .scroll(_, _, .some): true
        default: false
        }
    }
}
