/// Turns a spoken sentence into at most one command, as early as that is safe.
public struct SentenceReader: Sendable {
    public enum Reading: Equatable, Sendable {
        case command(Command)
        /// The sentence is not over, and what it means is not certain yet.
        case unsure
        /// The rest of a sentence that was already carried out.
        case done
        /// The sentence is over and is not a command.
        case unknown
    }

    private var isDone = false

    public init() {}

    /// Takes the words so far, or the whole sentence when it is over.
    public mutating func hear(_ words: String, isOver: Bool, isApp: (String) -> Bool) -> Reading {
        defer { if isOver { isDone = false } }
        guard !isDone else { return .done }
        guard isOver || CommandMatcher.isSafeEarly(words, isApp: isApp),
              let command = CommandMatcher.match(words, isApp: isApp) else { return isOver ? .unknown : .unsure }
        // After a stop the sentence stays open, so that "stop the music" can still pause it.
        isDone = command != .stop
        return .command(command)
    }
}
