/// Decides whether somebody who has gone quiet has finished, or has only stopped to think.
public enum TurnEnd {
    /// After so many seconds of silence few people go on with the same sentence. A higher number cuts in less often,
    /// and answers later.
    static let longest = 1.6
    /// It never gets silent beside a keyboard or a film, but nobody stops for that long in the middle of a sentence.
    static let longestWithoutWords = 3.5

    /// `silence` is how long no voice was heard, and `sameWords` how long no new word was recognized, in seconds. For
    /// `sinceWord` a sound after a pause is not taken for the beginning of a new word.
    /// `sure` tells how likely it is, from 0 to 1, that the sentence is over by its sound. It is asked only if needed.
    public static func isOver(silence: Double, sameWords: Double, sinceWord: Double, text: String, isCommand: Bool,
                              sure: () -> Float) -> Bool {
        // It never gets silent in a loud room, but after a whole command a second without another word means the same.
        if isCommand { return silence >= 0.3 || sameWords >= 1 }
        // Words also stop during an "um", which is never written down, so without silence this takes much longer.
        if silence >= longest || sinceWord >= longestWithoutWords { return true }
        guard silence >= 0.2 || sameWords >= 2, !needsMore(text) else { return false }
        let sure = Double(sure())
        // The longer the silence, the less sure the sound has to be. During an "um" it says almost zero.
        return sure >= 1 - silence / longest || (sameWords >= 2 && sure >= 0.1)
    }

    /// Whether the last word cannot be the end of a sentence.
    static func needsMore(_ text: String) -> Bool {
        guard let last = text.split(separator: " ").last else { return false }
        return openWords.contains(last.lowercased().filter { $0.isLetter || $0 == "'" })
    }

    /// Words such as "on", "that" and "it" are missing, because commands do end in them.
    private static let openWords: Set = [
        "a", "an", "the", "my", "your", "his", "our", "their", "and", "or", "but", "because", "if", "to", "of", "at",
        "for", "with", "from", "into", "about", "is", "are", "was", "were", "i", "i'm", "it's", "that's", "can", "will",
        "would", "should", "um", "uh", "open", "launch",
    ]
}
