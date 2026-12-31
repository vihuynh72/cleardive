import Foundation

/// The words of a sentence that say what it is about, and whether they are in a text.
public enum KeyWords {
    public static func of(_ said: String) -> [String] {
        var seen = Set<String>()
        return said.lowercased().replacing(#/\w+n['’]t\b|['’](?:s|re|ve|ll|d|m)\b/#, with: "").split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count > 1 && !common.contains($0) && seen.insert($0).inserted }
    }

    private static let common = Set("""
        about after again all also am an and any are as at be because been before being but by can could did do does doing done down \
        each even every few find first for from get give go going got had has have having he her here hers him his how if in into is it \
        its just know last let like look made make many may maybe me mine more most much must my need new next no nor not now of off on \
        once one only open or other our out over own please project projects put said same say see she should show so some something \
        still such take tell than that the their them then there these they thing things think this those through time to today together \
        too two under until up us use used very want was we were what when where which while who whom whose why will with work would \
        write yes yesterday yet you your
        """.split(separator: " ").map(String.init))

    /// Whether it says nothing about what a sentence is about.
    static func isCommon(_ word: String) -> Bool { common.contains(word) }

    /// "Judge", "judges" and "judging" begin the same. Of a short word only `all` its forms count, because "car" is not in "care".
    public static func forms(of word: String) -> (start: Substring, all: [String]) {
        guard let end = ["ing", "ers", "er", "ed", "es", "s"].first(where: { word.hasSuffix($0) && word.count - $0.count > 2 }) else {
            let start = word.count > 5 && word.hasSuffix("e") ? word.dropLast() : word[...]
            return (start, start.count > 3 ? [] : [word, word + "s"])
        }
        var start = word.dropLast(end.count)
        // "Running" comes from "run".
        if end != "s", let last = start.last, start.count > 3, start.dropLast().last == last { start.removeLast() }
        if start.count > 3 { return (start, []) }
        // "Runs" and "boxes" come from it as well. But "paper", "notes" and "letter" do not come from "pap", "not" and "let".
        if ["ing", "ed", "s"].contains(end) || end == "es" && "sxz".contains(start.last!) { return (start, [word, String(start), start + "s", start + "es"]) }
        let one = word.hasSuffix("s") ? word.dropLast() : word[...]
        return (one, [String(one), one + "s"])
    }

    /// Whether a word is in a text in one of its forms. The text has small letters.
    public static func has(_ word: String, in text: String) -> Bool {
        let forms = forms(of: word)
        // In a long text most lines have nothing like it, and that is quick to see.
        guard text.contains(forms.start) else { return false }
        let pattern = forms.all.isEmpty ? "\\b\(forms.start)" : "\\b(\(forms.all.joined(separator: "|")))\\b"
        return text.range(of: pattern, options: .regularExpression) != nil
    }
}

/// The text of a page or a document, also what is not in view.
enum WholeText {
    /// Whether somebody wants to know what is written there, so that it can come with the first look.
    static func isNeeded(for request: String) -> Bool {
        let asked = CommandMatcher.request(in: request).lowercased()
        return contains(asked, "^(read|explain|translate|proofread) |\\b(summar\\w+|tl;?dr|key points|main points?|main idea|gist)\\b")
            || CommandMatcher.isQuestion(request) && contains(asked, "\\b(says?|mentions?|mentioned|written|\(kinds))\\b")
    }

    private static func contains(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    private static let kinds = "(article|page|text|document|e?mail|message|assignment|essay|chapter|paper|pdf|thread|post|story|contract|recipe)s?"
    /// What a request says about reading, and not about what is read.
    private static let ofReading = "^(read|explain|translate|proofread|summar.*|gist|key|main|points?|idea|says?|mentions?|mentioned|written|\(kinds))$"

    /// Some browsers put a whole page into one line, so a long one is taken apart after a sentence, or wherever it has to be.
    private static func pieces(of line: String) -> [Substring] {
        var rest = line[...], pieces: [Substring] = []
        while rest.count > 600 {
            let part = rest.prefix(600), end = part.matches(of: #/[.!?]["”)]*(?=\s|[A-Z“"])/#).last?.range.upperBound ?? part.endIndex
            pieces.append(rest[..<end])
            rest = rest[end...].drop(while: \.isWhitespace)
        }
        return pieces + (rest.isEmpty ? [] : [rest])
    }

    /// As much of it as fits: the beginning, and from further down what has to do with the request. For a summary that is more.
    static func excerpt(of text: String, for request: String) -> String {
        let lines = text.replacing("\u{FFFC}", with: " ").split(whereSeparator: \.isNewline)
            .flatMap { pieces(of: $0.split(whereSeparator: \.isWhitespace).joined(separator: " ")) }
        let words = KeyWords.of(request).filter { !contains($0, ofReading) }
        let most = words.isEmpty ? 60_000 : 24_000
        guard lines.reduce(0, { $0 + $1.count }) > most else { return lines.joined(separator: "\n") }
        var chosen = Set<Int>(), room = most
        func add(_ i: Int) {
            guard lines.indices.contains(i), room > 0, chosen.insert(i).inserted else { return }
            room -= lines[i].count
        }
        for i in lines.indices where room > (words.isEmpty ? 0 : most * 2 / 3) { add(i) }
        let found = lines.indices.map { i in (i: i, hits: words.count { KeyWords.has($0, in: lines[i].lowercased()) }) }
        // A heading says little without what follows it.
        for place in found.filter({ $0.hits > 0 }).sorted(by: { ($0.hits, $1.i) > ($1.hits, $0.i) }) { for i in place.i - 1...place.i + 2 { add(i) } }
        var last = -1, parts: [Substring] = []
        for i in chosen.sorted() {
            if i > last + 1 { parts.append("(…)") }
            parts.append(lines[i])
            last = i
        }
        return (parts + (last < lines.count - 1 ? ["(…)"] : [])).joined(separator: "\n")
    }
}
