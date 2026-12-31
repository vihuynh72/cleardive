import Foundation

/// What the notch says about one request while it is worked on. All of it follows from what has happened and when, so nothing
/// in here waits. Points in time are in seconds since the reference date.
public struct Commentary: Sendable {
    /// The person's own words, corrected where they were misheard.
    private var wish: String
    /// What the model calls it. New words need a new title, and until that comes the old one stays.
    private var title: String?, needsTitle = true
    /// When the clock began. It stands while the person has the Mac.
    private var start: Double, pausedAt: Double?, isAsked = false
    /// When something was done for the last words first.
    private var firstStep: Double?
    /// The part it is at, and the one that takes over at a time.
    private var part: (text: String, from: Double)?, next: (text: String, from: Double)?
    /// The text that was typed last, and what is about to happen that cannot be undone.
    private var typed: String?, careful: String?
    private var question: (words: String, answers: [String], picked: String?)?
    /// What it was asked for goes on by itself when the request is over.
    public var handsOver = false
    private var end: NotchState?
    private let model: String, tip: String

    /// `model` is the one that has to answer. `tip` stands below the title until there is more to say.
    public init(_ wish: String, at now: Double, model: String, tip: String = "") {
        (self.wish, start, self.model, self.tip) = (wish, now, model, tip)
    }

    /// How long it has worked, without the pauses.
    public func elapsed(at now: Double) -> Double { (pausedAt ?? now) - start }

    /// The person has said something while the work goes on. The clock begins again, because it is about their last wish.
    public mutating func hear(_ words: String, at now: Double) {
        // While macOS waits for an answer, nothing goes on for these words either.
        (start, pausedAt, firstStep, careful) = (now, isAsked && pausedAt != nil ? now : nil, nil, nil)
        if let asked = question {
            question = Self.pick(words, from: asked.answers).map { (asked.words, asked.answers, $0) }
        } else {
            (wish, needsTitle, typed) = (words, true, nil)
        }
    }

    /// The answer that these words mean, when it is clear which one.
    private static func pick(_ words: String, from answers: [String]) -> String? {
        if answers.contains(words) { return words }
        let said = words.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        let meant = answers.filter { $0.localizedStandardContains(said) || said.localizedStandardContains($0) }
        return meant.count == 1 ? meant[0] : nil
    }

    public mutating func take(_ event: Pilot.Event, at now: Double) {
        switch event {
        case .looking:
            if let pausedAt { start += now - pausedAt }
            pausedAt = nil
        case .heard(let words): wish = words
        case .steppedBack(let isAsked): (pausedAt, careful, self.isAsked) = (now, nil, isAsked)
        case .asking(let words, let answers): question = (words, answers, nil)
        case .finished(let text):
            let text = text.isEmpty ? "Done" : text
            end = handsOver ? .began(text) : .did(text, took: elapsed(at: now))
        case .failed(let reason): end = .trouble(reason, after: elapsed(at: now))
        case .saying(let text):
            (question, careful) = (nil, nil)
            if needsTitle { (title, needsTitle, part, next) = (text, false, nil, nil) } else { turn(to: text, at: now) }
        case .doing(let step, let isCareful):
            (careful, firstStep) = (isCareful ? step : nil, firstStep ?? now)
            // Without a title the notch would close here, and open again a moment later.
            if !needsTitle || isCareful { question = nil }
            typed = Step.typed(in: step) ?? typed
            // That only matters while nothing else happens.
            if Step.asksAHelper(step) { turn(to: step, at: now + 1) } else if Step.asksAHelper(next?.text ?? "") { next = nil }
        default: break
        }
    }

    /// Nobody can read what is gone at once. So a part is not named before the work takes a while, and each one stays a moment.
    private mutating func turn(to text: String, at now: Double) {
        if let next, next.from <= now { part = next }
        guard text != next?.text else { return }
        next = (text, max(now, start + 3, (part?.from ?? 0) + 1.2))
    }

    public func state(at now: Double) -> NotchState {
        if let end { return end }
        if let question, question.picked == nil || now < min(start + Self.patience, (firstStep ?? now) + 1) {
            return .asking(question.words, answers: question.answers, picked: question.picked)
        }
        if let pausedAt { return .paused(name(at: now) ?? wish, after: pausedAt - start, isAsked: isAsked) }
        let part = next.flatMap { $0.from <= now ? $0.text : nil } ?? part?.text
        if let careful {
            // What is sent can be checked while it waits. A number or a name that went into a form says less than the part.
            let text = typed.flatMap { $0.contains(" ") || part == nil ? "“\($0)”" : nil }
            return .working(careful, part: text ?? part ?? "", since: start)
        }
        guard let name = name(at: now) else { return .thinking(since: start, model: now < start + 5 ? nil : model) }
        return .working(name, part: part ?? tip, since: start)
    }

    /// The title usually comes right after the first step. When it does not, the person's own words have to do.
    private func name(at now: Double) -> String? {
        if needsTitle, let firstStep, now >= firstStep + 1 { wish } else { title }
    }

    /// When it says something else without anything new, if it does.
    public func change(after now: Double) -> Double? {
        guard end == nil else { return nil }
        let times = [question?.picked.map { _ in start + Self.patience }, firstStep.map { $0 + 1 }, next?.from, start + 5]
        return times.compactMap { $0 }.filter { $0 > now }.min()
    }

    /// How long the answer that was picked stays on show, if nothing else is said. Most models have gone on by then, and the
    /// notch does not close and open again in between.
    private static let patience = 2.0
}
