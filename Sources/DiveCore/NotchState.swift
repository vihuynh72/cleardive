/// What the notch is showing.
public enum NotchState: Equatable, Sendable {
    /// Nothing but the notch itself.
    case asleep
    /// The pointer is on the notch, so it says what it is.
    case peek
    /// The same while the setup is not finished: it says how to go on.
    case halfway
    /// The card that leads to the missing permissions.
    case setup
    /// The person types what they want, below this question or a hint when it is empty.
    case typing(String)
    /// The speech model is on its way, from 0 to 1. At 1 only the microphone still has to open.
    case loading(Double)
    /// The microphone is open. The words are not shown while they are spoken, only that there is a voice.
    case listening
    /// This was just done.
    case did(String)
    /// Everything was stopped.
    case stopped
    /// These words were not meant for the Mac, or not understood.
    case missed(String)
    /// The AI is at work on what it understood. `step` is what it does now. Both are empty while it is still thinking
    /// about what was heard, because the words can be wrong until then.
    case working(request: String, step: String)
    /// The AI makes way for the person, and goes on when they pause.
    case steppedBack
    /// The AI cannot go on without an answer.
    case asking(String)
    /// The voice check: a command to read aloud, what was heard of it, and how far along it is.
    case reading(say: String, heard: String, progress: String)
    /// Something did not work, in words for the person.
    case trouble(String)

    /// Whether the pointer may open and close the notch. Nothing else changes these.
    public var isResting: Bool { self == .asleep || self == .peek || self == .halfway }

    /// Whether a voice may be heard now, and has to show.
    public var mayHear: Bool {
        switch self {
        case .asleep, .peek, .halfway, .setup, .typing, .loading: false
        default: true
        }
    }

    /// A request is worked on, so its corner is ready to leave.
    public var isUnderway: Bool { if case .working = self { true } else { false } }

    /// Whether the corner brings it home when it is out as the cursor.
    public var comesWithTheCorner: Bool {
        switch self {
        case .asking, .did, .stopped, .trouble: true
        default: false
        }
    }

    /// How long it stays before it makes room again: for as long as it takes to read. Nil for what stays until something happens.
    public var stay: Duration? {
        switch self {
        case .did(let text): .seconds(max(2.5, 1.5 + 0.06 * Double(text.count)))
        case .stopped: .seconds(1.5)
        case .missed: .milliseconds(700)
        case .trouble(let text): .seconds(3 + 0.06 * Double(text.count))
        default: nil
        }
    }
}
