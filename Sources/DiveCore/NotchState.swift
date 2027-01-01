/// What the notch is showing. Points in time are in seconds since the reference date.
public enum NotchState: Equatable, Sendable {
    /// What a typed text is for. A request goes away with a click elsewhere. Anything else stays, because a key or an address is mostly
    /// copied there. Of a `secret` only dots can be seen.
    public enum Typed: Sendable { case request, thing, secret }

    /// Nothing but the notch itself.
    case asleep
    /// The pointer is on the notch, so it says what it is.
    case peek
    /// The same while the setup is not finished: it says how to go on.
    case halfway
    /// The card that leads to the missing permissions.
    case setup
    /// The person types what they want, or the answer to a question. `why` is for somebody who had wanted to speak.
    case typing(String = "", answers: [String] = [], why: String = "", for: Typed = .request)
    /// The speech models are on their way, from 0 to 1.
    case loading(Double)
    /// The microphone is open, or about to be as long as it is not ready. The words are not shown while they are spoken, only
    /// that there is a voice. It can say how to begin.
    case listening(String = "", such: String = "", isReady: Bool = true)
    /// A known command, in one word. Nothing opens for it.
    case command(String)
    /// It has heard a request. The words can be wrong until the model has made something of them, so they are not shown.
    /// When the model is slow, it says which one it waits for.
    case thinking(since: Double, model: String? = nil)
    /// What it does, and the part it is at.
    case working(String, part: String = "", since: Double)
    /// It makes way for the person, and goes on when they pause, or have answered what macOS asks.
    case paused(String, after: Double, isAsked: Bool = false)
    /// It cannot go on without an answer. The one that was given stays on show for a moment.
    case asking(String, answers: [String] = [], picked: String? = nil)
    /// What is true now, and what proves it. With the time it took when that matters.
    case did(String, proof: String = "", took: Double? = nil)
    /// Work has begun that goes on by itself.
    case began(String)
    /// Everything was stopped, after so many seconds of work.
    case stopped(after: Double? = nil)
    /// These words were not understood.
    case missed(String)
    /// The voice check: a command to read aloud, what was heard of it, and how far along it is.
    case reading(say: String, heard: String, progress: String)
    /// Something did not work: what is wrong, and after the first sentence what the person can do about it.
    case trouble(String, after: Double? = nil)

    /// Whether the pointer may open and close the notch. Nothing else changes these.
    public var isResting: Bool { self == .asleep || self == .peek || self == .halfway }

    /// Whether a voice may be heard now, and has to show.
    public var mayHear: Bool {
        switch self {
        case .asleep, .peek, .halfway, .setup, .typing, .loading: false
        default: true
        }
    }

    /// Whether the person may want to type now, or to see the menu, while there is something else on the notch.
    public var offersMore: Bool {
        switch self {
        case .listening, .command, .did, .stopped, .missed, .trouble: true
        default: false
        }
    }

    /// A request is worked on, so its corner is ready to leave.
    public var isUnderway: Bool {
        switch self {
        case .thinking, .working, .asking(_, _, picked: .some): true
        default: false
        }
    }

    /// Whether the corner brings it home when it is out as the cursor.
    public var comesWithTheCorner: Bool {
        switch self {
        case .asking, .did, .began, .stopped, .trouble: true
        default: false
        }
    }

    /// How long it stays before it makes room again: for as long as it takes to read. Nil for what stays until something happens.
    public var stay: Duration? {
        switch self {
        case .command: .milliseconds(900)
        case .did(let text, let proof, _): .seconds(max(2.5, 1.5 + 0.06 * Double(text.count + proof.count)))
        case .began: .seconds(4)
        case .stopped: .seconds(1.5)
        case .missed: .milliseconds(700)
        case .trouble(let text, _): .seconds(3 + 0.06 * Double(text.count))
        default: nil
        }
    }

    /// What is said aloud to somebody who cannot see it.
    public var news: String? {
        switch self {
        case .working(let title, _, _): title
        case .asking(let question, let answers, nil): ([question] + answers).joined(separator: ", ")
        case .typing(let question, let answers, _, _): question.isEmpty ? nil : ([question] + answers).joined(separator: ", ")
        case .did(let text, let proof, _): proof.isEmpty ? text : "\(text). \(proof)"
        case .began(let text), .trouble(let text, _): text
        default: nil
        }
    }
}
