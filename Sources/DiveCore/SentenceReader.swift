/// Turns a spoken sentence into at most one command, as early as that is safe.
public struct SentenceReader: Sendable {
    public enum Reading: Equatable, Sendable {
        case command(Command)
        /// The sentence is not over, and what it means is not certain yet.
        case unsure
        /// The rest of a sentence that was already carried out.
        case done
        /// The sentence is over, and after the command that was carried out early came something else.
        case rest(String)
        /// The sentence is over and is not a command.
        case unknown
    }

    /// Whether nothing else that is said in this sentence matters.
    public private(set) var isDone = false
    /// How many words the command had that was carried out early.
    private var used = 0
    private var isMore = false

    public init() {}

    /// Whether two texts have the same words. Capitals and full stops only come with the end of a sentence.
    public static func areSame(_ a: String, _ b: String) -> Bool { letters(a) == letters(b) }

    /// Whether two recognizers can have heard the same words. Told which names to expect, a recognizer hears them in
    /// anything, so what it says alone is worth nothing. Of 27 commands that only the second one understood, 25 were alike.
    public static func areAlike(_ a: String, _ b: String) -> Bool {
        let a = letters(a), b = letters(b)
        // How many letters have to be changed, added or taken away to get from one to the other.
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var next = [i + 1]
            for (j, y) in b.enumerated() { next.append(min(row[j + 1] + 1, next[j] + 1, row[j] + (x == y ? 0 : 1))) }
            row = next
        }
        return Double(row[b.count]) <= 0.45 * Double(max(a.count, b.count))
    }

    private static func letters(_ text: String) -> [Character] { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// The person goes on with the last sentence, so the words so far are only the new ones from now on.
    public mutating func goOn() { (isMore, isDone) = (true, false) }

    /// Takes the words so far, or the whole sentence when it is over.
    public mutating func hear(_ words: String, isOver: Bool, isApp: (String) -> Bool) -> Reading {
        defer { if isOver { (isMore, isDone) = (false, false) } }
        if isMore {
            // The new words belong to a request, whatever they mean by themselves. Only a stop never waits.
            let wasStopped = isDone
            if !isOver { isDone = CommandMatcher.match(words, isApp: isApp) == .stop }
            return !isDone ? isOver ? .unknown : .unsure : wasStopped ? .done : .command(.stop)
        }
        if isDone {
            let rest = words.split(separator: " ").dropFirst(used)
            let says = rest.contains { !Self.fillers.contains($0.lowercased().filter(\.isLetter)) }
            return isOver && says ? .rest(rest.joined(separator: " ")) : .done
        }
        guard isOver || CommandMatcher.isSafeEarly(words, isApp: isApp),
              let command = CommandMatcher.match(words, isApp: isApp) else { return isOver ? .unknown : .unsure }
        // After a stop the sentence stays open, so that "stop the music" can still pause it.
        isDone = command != .stop
        used = words.split(separator: " ").count
        return .command(command)
    }

    /// What people add to a command without asking for more.
    private static let fillers: Set = ["", "and", "then", "please", "now", "for", "me", "thanks", "thank", "you", "okay", "ok", "um", "uh"]
}
