import Foundation

/// What the notch says about one request while it is worked on. All of it follows from what has happened and when, so nothing
/// in here waits. Points in time are in seconds since the reference date.
public struct Commentary: Sendable {
    /// The person's own words, corrected where they were misheard.
    private var wish: String
    /// What the model calls it. New words need a new title, and until that comes the old one stays.
    private var title: String?, needsTitle = true
    /// When the clock began. It stands while the person has the Mac.
    private var start: Double, pausedAt: Double?
    /// When something was done for the last words first.
    private var firstStep: Double?
    /// What is about to happen that cannot be undone.
    private var careful: String?
    private var question: String?
    private var end: NotchState?
    private let model: String

    /// `model` is the one that has to answer.
    public init(_ wish: String, at now: Double, model: String) { (self.wish, start, self.model) = (wish, now, model) }

    /// How long it has worked, without the pauses.
    public func elapsed(at now: Double) -> Double { (pausedAt ?? now) - start }

    /// The person has said something while the work goes on. The clock begins again, because it is about their last wish.
    public mutating func hear(_ words: String, at now: Double) {
        (start, pausedAt, firstStep, careful) = (now, nil, nil, nil)
        if question == nil { (wish, needsTitle) = (words, true) }
        question = nil
    }

    public mutating func take(_ event: Pilot.Event, at now: Double) {
        switch event {
        case .looking:
            if let pausedAt { start += now - pausedAt }
            pausedAt = nil
        case .heard(let words): wish = words
        case .steppedBack: (pausedAt, careful) = (now, nil)
        case .asking(let words, let answers): question = ([words] + answers).joined(separator: " ")
        case .finished(let text): end = .did(text.isEmpty ? "Done" : text, took: elapsed(at: now))
        case .failed(let reason): end = .trouble(reason, after: elapsed(at: now))
        case .saying(let text):
            (question, careful) = (nil, nil)
            if needsTitle { (title, needsTitle) = (text, false) }
        case .doing(let step, let isCareful):
            (question, careful, firstStep) = (nil, isCareful ? step : nil, firstStep ?? now)
        default: break
        }
    }

    public func state(at now: Double) -> NotchState {
        if let end { return end }
        if let question { return .asking(question) }
        if let pausedAt { return .paused(name(at: now) ?? wish, after: pausedAt - start) }
        guard let name = careful ?? name(at: now) else { return .thinking(since: start, model: now < start + 5 ? nil : model) }
        return .working(name, since: start)
    }

    /// The title usually comes right after the first step. When it does not, the person's own words have to do.
    private func name(at now: Double) -> String? {
        if needsTitle, let firstStep, now >= firstStep + 1 { wish } else { title }
    }

    /// When it says something else without anything new, if it does.
    public func change(after now: Double) -> Double? {
        guard end == nil else { return nil }
        return [firstStep.map { $0 + 1 }, start + 5].compactMap { $0 }.filter { $0 > now }.min()
    }
}
