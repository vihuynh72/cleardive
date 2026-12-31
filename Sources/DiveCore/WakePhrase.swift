/// "Clear Dive", which opens the ears of the app without a click. It is found in what a recognizer has written: the two words
/// are so rare next to each other that four hours of talk did not hold them once.
public enum WakePhrase {
    private static let clear: Set = ["clear", "cleared", "claire", "clare"], dive: Set = ["dive", "dives"]
    /// What is written instead of one of them when somebody has an accent or speaks fast.
    private static let almostClear: Set = ["lear", "near", "here", "there", "their", "care", "mere", "layer", "clue"]
    private static let almostDive: Set = ["die", "dies", "dye", "dyes", "dime", "time"]

    /// What comes after the phrase, wherever it stands. Nil when it is not there.
    public static func rest(of text: String) -> String? {
        find(in: text) { (clear.contains($0) && (dive.contains($1) || almostDive.contains($1))) || (almostClear.contains($0) && dive.contains($1)) }
            .map { rest(of: $0.rest) ?? $0.rest }
    }

    /// The text without the phrase at its beginning, for somebody who says it although nobody is asleep. There it has to be
    /// understood exactly, or a request that begins like it would lose its first words.
    public static func without(_ text: String) -> String {
        guard let found = find(in: text, where: { clear.contains($0) && dive.contains($1) }), found.before.allSatisfy(["hey", "hi", "okay", "ok", "a"].contains)
        else { return text }
        return found.rest
    }

    /// What somebody who dictates wants from the app itself, as in "Clear Dive, scroll down". Nil when they write about it, as in
    /// "Clear Dive is an app" or "Clear Dive types what you say".
    public static func call(in text: String) -> String? {
        let rest = without(text)
        guard rest != text else { return nil }
        let next = rest.prefix { !$0.isWhitespace }.lowercased().filter { $0.isLetter }
        let isVerb = next.hasSuffix("s") && !["ss", "us"].contains(where: next.hasSuffix)
        // A comma or a full stop after the phrase says it too.
        let isApart = text.dropLast(rest.count).last { !$0.isWhitespace }?.isPunctuation == true
        return isApart || rest.isEmpty || !isVerb && !abouts.contains(next) ? rest : nil
    }

    private static let abouts: Set = ["can", "cant", "could", "will", "wont", "would", "should", "had", "did", "never", "always", "also", "only", "just", "and", "or",
                                      "for", "in", "on", "at", "with", "made", "came", "got", "became", "app", "team", "itself"]

    /// The first two words next to each other that it is true for, with what stands before and after them.
    private static func find(in text: String, where isPhrase: (String, String) -> Bool) -> (before: [String], rest: String)? {
        let words = text.split(whereSeparator: \.isWhitespace), plain = words.map { $0.lowercased().filter(\.isLetter) }
        // Some take it for a name and write it as one word.
        if let i = plain.firstIndex(of: "cleardive") { return (Array(plain[..<i]), words[(i + 1)...].joined(separator: " ")) }
        guard let i = plain.indices.dropLast().first(where: { isPhrase(plain[$0], plain[$0 + 1]) }) else { return nil }
        return (Array(plain[..<i]), words[(i + 2)...].joined(separator: " "))
    }
}
