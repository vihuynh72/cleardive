import Foundation

/// Finds the person's own names in what a recognizer has written. It hears them right and spells them as it likes, so they are
/// compared by their sound: "Cogni" is Cognee, and "Parade F" is Paradev.
public struct SoundAlikes {
    private let names: [(name: String, letters: String, sound: [Character], words: Int)]
    /// Whether a word is one that everybody knows, as it is written.
    let isKnown: (String) -> Bool

    public init(_ names: [String], isKnown: @escaping (String) -> Bool) {
        self.names = names.map { ($0, Self.letters($0), Self.sound(of: $0), $0.split(separator: " ").count) }
        self.isKnown = isKnown
    }

    public func corrected(_ text: String) -> String {
        guard !names.isEmpty else { return text }
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init), i = 0
        while i < words.count {
            // The longest name first, so that "Vi Huynh" is found before "Vi".
            for count in stride(from: min(4, words.count - i), to: 0, by: -1) {
                guard let name = name(in: words[i..<i + count], after: i > 0 ? words[i - 1] : nil) else { continue }
                words.replaceSubrange(i..<i + count, with: [name])
                break
            }
            i += 1
        }
        return words.joined(separator: " ")
    }

    /// The name that these words are meant to be, with whatever stood around them.
    private func name(in words: ArraySlice<String>, after before: String?) -> String? {
        // A name does not go on behind a comma, only behind an initial such as "V."
        guard words.dropLast().allSatisfy({ $0.last!.isLetter || $0.count == 2 && $0.last == "." }) else { return nil }
        let text = words.joined(separator: " ")
        let start = text.prefix { !$0.isLetter && !$0.isNumber }, rest = text.dropFirst(start.count)
        var end = String(rest.reversed().prefix { !$0.isLetter && !$0.isNumber }.reversed()), heard = String(rest.dropLast(end.count))
        for mark in ["'s", "’s"] where heard.hasSuffix(mark) { (heard, end) = (String(heard.dropLast(2)), mark + end) }
        let letters = Self.letters(heard), sound = Self.sound(of: heard)
        guard letters.count >= 2, !names.contains(where: { $0.name == heard }) else { return nil }
        let parts = heard.split(separator: " ").map { $0.filter { $0.isLetter || $0 == "'" } }.filter { !$0.isEmpty }
        // The first word of a sentence has a capital letter anyway.
        let isAtTheStart = before.map { ".?!".contains($0.last!) } ?? true
        var isUnusual: Bool { parts.enumerated().contains { ($0 > 0 || !isAtTheStart) && $1.first!.isUppercase || !isKnown($1.lowercased()) } }
        // "I will call you" has nothing to do with somebody called Will.
        guard isUnusual || !(parts.count == 1 && KeyWords.isCommon(heard.lowercased())) else { return nil }
        let found = names.first { name in
            // The same letters: "in notion" is meant to be Notion, and "a notion" is not.
            if name.letters == letters { return isUnusual || !Dictation.articles.contains(before?.lowercased() ?? "") }
            if name.sound == sound { return sound.count >= 3 && isUnusual }
            return parts.count == name.words && name.sound.count >= 5 && name.sound.first == sound.first
                && Self.distance(name.sound, sound) <= name.sound.count / 5 && parts.contains { !isKnown($0) }
        }
        return found.map { start + $0.name + end }
    }

    /// The names that somebody has put right in a text by hand: what stands there now instead of something that sounds the same.
    /// Whatever else they have changed says nothing about names.
    public func learned(from typed: String, to now: String) -> [String] {
        let old = typed.split(whereSeparator: \.isWhitespace).map(String.init), new = now.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !old.isEmpty, old.count <= 400, new.count <= 4000 else { return [] }
        // How many words are the same, in the same order, from each place on.
        var same = Array(repeating: Array(repeating: 0, count: new.count + 1), count: old.count + 1)
        for i in old.indices.reversed() {
            for j in new.indices.reversed() { same[i][j] = old[i] == new[j] ? same[i + 1][j + 1] + 1 : max(same[i + 1][j], same[i][j + 1]) }
        }
        var names: [String] = [], i = 0, j = 0, start = (0, 0)
        func compare() {
            let wrong = old[start.0..<i], right = new[start.1..<j]
            guard (1...3).contains(wrong.count), (1...3).contains(right.count) else { return }
            let name = right.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters), heard = wrong.joined(separator: " ")
            let a = Self.sound(of: heard), b = Self.sound(of: name)
            guard b.count >= 3, Self.letters(heard) != Self.letters(name), a == b || a.first == b.first && Self.distance(a, b) <= b.count / 5,
                  name.split(separator: " ").contains(where: { !isKnown($0.lowercased()) }) else { return }
            names.append(name)
        }
        while i < old.count, j < new.count {
            if old[i] == new[j], same[i][j] == same[i + 1][j + 1] + 1 {
                // What stands before the first word that is the same can be somebody else's text.
                if i > 0 { compare() }
                (i, j) = (i + 1, j + 1)
                start = (i, j)
            } else if same[i + 1][j] >= same[i][j + 1] { i += 1 } else { j += 1 }
        }
        if start != (0, 0) {
            // The last words of the text, and as many of those that stand there now.
            (i, j) = (old.count, min(new.count, start.1 + old.count - start.0))
            compare()
        }
        return names
    }

    private static func letters(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacing("đ", with: "d").filter { $0.isLetter || $0.isNumber }
    }

    /// One sign for each sound that people and recognizers can tell apart: all vowels are one, and so are d and t.
    static func sound(of text: String) -> [Character] {
        var letters = letters(text)
        for (written, spoken) in [("tch", "$"), ("sch", "$"), ("sh", "$"), ("ch", "$"), ("ph", "f"), ("gh", ""), ("ck", "k"), ("qu", "kw"), ("th", "t"),
                                  ("wh", "w"), ("x", "ks"), ("ce", "se"), ("ci", "si"), ("cy", "sy")] { letters = letters.replacing(written, with: spoken) }
        let same: [Character: Character] = ["c": "k", "q": "k", "g": "k", "z": "s", "v": "f", "d": "t", "b": "p", "j": "$",
                                            "e": "a", "i": "a", "o": "a", "u": "a", "y": "a"]
        var sound: [Character] = []
        for (i, letter) in letters.enumerated() {
            let next = letters.dropFirst(i + 1).first
            // Nobody hears an h without a vowel behind it, or an e at the end.
            if letter == "h", !(next.map("aeiouy".contains) ?? false) { continue }
            if letter == "e", next == nil, sound.last != "a", sound.contains("a") { continue }
            let sign = same[letter] ?? letter
            if sign != sound.last { sound.append(sign) }
        }
        return sound
    }

    /// How many sounds have to be changed, added or taken away.
    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var next = [i + 1]
            for (j, y) in b.enumerated() { next.append(min(row[j + 1] + 1, next[j] + 1, row[j] + (x == y ? 0 : 1))) }
            row = next
        }
        return row[b.count]
    }
}
