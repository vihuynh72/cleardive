import Foundation

/// Makes text out of what somebody dictates. The recognizer has left out every "um" already, and has put in the commas.
public enum Dictation {
    /// What follows from a sentence, in this order.
    public enum Step: Equatable, Sendable {
        /// "\n" is a new line.
        case write(String)
        /// What was written last goes away again.
        case takeBack
        /// A key such as "return" or "tab".
        case press(String)
        /// That was all. With what is to happen next, such as "send it", or nothing.
        case end(then: String)
    }

    private enum Order {
        /// Between any two commas or full stops, because nobody writes that.
        case anywhere(Step)
        /// Only as the last sentence and with nothing around it, because "if it looks good, send it", "can you send it?" and "then
        /// press enter" are text.
        case atTheEnd(Step)
    }

    private static let orders: [String: Order] = {
        var table: [String: Order] = [:]
        func add(_ order: Order, _ phrases: String) { for phrase in phrases.split(separator: "|") { table[String(phrase)] = order } }
        add(.anywhere(.write("\n")), "new line|newline|next line")
        add(.anywhere(.write("\n\n")), "new paragraph|next paragraph")
        add(.anywhere(.takeBack), "scratch that|strike that")
        add(.anywhere(.end(then: "")), "stop dictating|stop dictation|stop the dictation|end dictation|end the dictation|finish dictating|done dictating|i'm done dictating")
        add(.atTheEnd(.end(then: "")), "stop|stop it|stop listening")
        add(.atTheEnd(.end(then: "send it")), "send it|send that|send this|send the message")
        add(.atTheEnd(.takeBack), "undo|undo that|delete that|remove that|take that back|delete the last sentence")
        add(.atTheEnd(.press("return")), "press enter|press return|hit enter|hit return")
        add(.atTheEnd(.press("tab")), "press tab|next field|go to the next field")
        return table
    }()
    private static let marks: [String: Character] = [
        "comma": ",", "period": ".", "full stop": ".", "question mark": "?", "exclamation mark": "!", "exclamation point": "!",
        "colon": ":", "semicolon": ";",
    ]
    private static let openings: Set = [
        "start dictating", "start dictation", "start the dictation", "begin dictation", "dictate", "dictation", "take dictation",
        "let me dictate", "i want to dictate", "take this down", "write this down", "write what i say", "type what i say",
    ]

    /// What comes after "start dictating" in the same breath. Nil when the text does not begin with that.
    public static func begun(by said: String) -> String? {
        var parts = parts(of: said)[...]
        while let first = parts.first, plain(first).isEmpty { parts.removeFirst() }
        guard let first = parts.first, openings.contains(plain(first)) else { return nil }
        return parts.dropFirst().joined(separator: " ")
    }

    /// Whether they are only orders, with nothing to write.
    public static func isOnlyAnOrder(_ said: String) -> Bool {
        let steps = steps(in: said)
        return !steps.isEmpty && steps.allSatisfy { if case .write = $0 { false } else { true } }
    }

    /// Whether it ends with something that cannot be taken back, as "send it". After "send it" can come "to Kim tomorrow".
    public static func endsForGood(_ said: String) -> Bool {
        switch steps(in: said).last {
        case .press("return"): true
        case .end(let wish): !wish.isEmpty
        default: false
        }
    }

    /// Whether nothing follows that belongs to the same sentence.
    public static func endsWithAnOrder(_ said: String) -> Bool {
        // Without the last part something else comes out, unless that is text.
        let all = parts(of: said)
        guard let last = all.last, orders[plain(last)] != nil || orders[bare(last)] != nil || !withoutBreak(last).breaks.isEmpty else { return false }
        guard case .write(let text) = steps(in: said).last else { return true }
        return !text.hasSuffix(last)
    }

    public static func steps(in said: String) -> [Step] {
        var steps: [Step] = [], text: [String] = []
        func write() {
            let words = text.joined(separator: " ").replacing(#/ ?\n ?/#, with: "\n")
            if !words.isEmpty { steps.append(.write(capitalized(words))) }
            text = []
        }
        let all = parts(of: said)
        // "Send it, please." ends with the order, and not with the word after it.
        let end = all.lastIndex { !plain($0).isEmpty } ?? 0
        // What comes after something that was taken back begins a sentence again.
        var isAfresh = false
        sentences: for (i, part) in all.enumerated() {
            let word = plain(part)
            if let mark = marks[word], let before = text.popLast() {
                text.append(before.trimmingEnd(where: \.isPunctuation) + String(mark))
                continue
            }
            let isSentence = i == end && all[..<i].last { !isAside($0) }.map { ".?!".contains($0.last!) } ?? true
            let step: Step? = if case .anywhere(let step)? = orders[word] { step }
                else if isSentence, case .atTheEnd(let step)? = orders[bare(part)] { step } else { nil }
            switch step {
            case nil:
                var (words, breaks) = withoutBreak(part)
                if isAfresh { (words, isAfresh) = (words.prefix(1).uppercased() + words.dropFirst(), false) }
                text += breaks.isEmpty ? [words] : [words, breaks]
            case .write(let breaks): text.append(breaks)
            case let step?:
                // "Okay" and "no, wait" lead over to the order.
                while let last = text.last, isAside(last) { text.removeLast() }
                isAfresh = step == .takeBack
                if isAfresh, !text.isEmpty {
                    text.removeLast()
                    while let last = text.last, !".?!\n".contains(last.last!) { text.removeLast() }
                } else {
                    write()
                    steps.append(step)
                }
                if case .end = step { return steps }
                if i == end { break sentences }
            }
        }
        write()
        return steps
    }

    /// Cut behind every comma, full stop and the like, which stays.
    private static func parts(of said: String) -> [String] {
        var parts: [String] = [], words: [Substring] = []
        for word in said.split(whereSeparator: \.isWhitespace) {
            words.append(word)
            guard ".,;:?!".contains(word.last!) else { continue }
            parts.append(words.joined(separator: " "))
            words = []
        }
        return words.isEmpty ? parts : parts + [words.joined(separator: " ")]
    }

    private static func plain(_ part: String) -> String {
        CommandMatcher.request(in: part).lowercased().replacing("’", with: "'")
    }

    /// Without what people say to be polite. Whatever else stands around an order makes it a sentence of their text.
    private static func bare(_ part: String) -> String {
        guard !part.hasSuffix("?") else { return "" }
        var words = part.lowercased().replacing("’", with: "'").split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
        while let first = words.first, ["okay", "ok", "alright", "please"].contains(first) { words.removeFirst() }
        while let last = words.last, ["please", "now", "thanks"].contains(last) { words.removeLast() }
        return words.joined(separator: " ")
    }

    private static func isAside(_ part: String) -> Bool { ["", "no", "wait", "no wait", "sorry"].contains(plain(part)) }

    /// "Dear Sam new line," without a comma before it. After "a" or "the" it is a thing that somebody talks about.
    private static func withoutBreak(_ part: String) -> (words: String, breaks: String) {
        let words = part.split(separator: " ")
        for (phrase, breaks) in [("new line", "\n"), ("newline", "\n"), ("new paragraph", "\n\n")] {
            let n = phrase.split(separator: " ").count
            guard part.last?.isPunctuation == true, words.count > n, plain(words.suffix(n).joined(separator: " ")) == phrase,
                  words[words.count - n - 1].first?.isLowercase == false || !articles.contains(String(words[words.count - n - 1])) else { continue }
            return (words.dropLast(n).joined(separator: " "), breaks)
        }
        return (part, "")
    }

    static let articles: Set = ["a", "an", "the", "this", "that", "each", "every", "one", "another", "no", "my", "your", "our", "his", "her", "their",
                                "its", "some", "any", "first", "last", "whole", "next", "more"]

    /// Every line begins with a capital letter.
    private static func capitalized(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            .map { $0 == 0 ? String($1) : $1.prefix(1).uppercased() + $1.dropFirst() }.joined(separator: "\n")
    }

    // MARK: - Corrections

    private static let announces = #/(?i)[,.;:?!]\s+(?:oh,?\s+)?(?:(?:no|wait|sorry|actually|rather|correction)\b|(?:i mean|or rather|make that|make it)\b)/#
    private static let word = #/[\p{L}\p{N}]+(?:['’.,:][\p{L}\p{N}]+)*/#

    /// The text in pieces, and whether they may correct themselves in one, as in "at ten, no, at eleven". A piece is as short as
    /// that allows, because nobody may touch the rest.
    public static func pieces(of text: String) -> [(text: String, mayBeWrong: Bool)] {
        var pieces: [(text: String, mayBeWrong: Bool)] = []
        var rest = text[...]
        while !rest.isEmpty {
            let end = rest.firstMatch(of: #/[.?!]\s+|\n+/#)?.range.upperBound ?? rest.endIndex
            let piece = String(rest[..<end])
            rest = rest[end...]
            // "Sorry, four." corrects what was said before it, and after "at ten, no?" comes what they meant.
            let isAnnounced = pieces.last?.text.matches(of: announces).last.map { pieces.last!.text[$0.range.upperBound...].allSatisfy { !$0.isLetter && !$0.isNumber } } == true
            if isAnnounced || ". \(piece)".prefixMatch(of: announces) != nil, let last = pieces.last, !last.text.hasSuffix("\n") {
                pieces[pieces.count - 1] = (last.text + piece, true)
            } else {
                pieces.append((piece, piece.contains(announces)))
            }
        }
        return pieces
    }

    /// Whether it may correct the sentence before it, as in "Sorry, four."
    public static func mayCorrectTheLast(_ text: String) -> Bool {
        text.split(separator: " ").count <= 6 && ". \(text)".prefixMatch(of: announces) != nil
    }

    /// Whether a model has only carried out the correction: in their own words, with what they said last, and in the same order,
    /// because "blue instead of green" is something else than "green instead of blue".
    public static func isFaithful(_ new: String, to said: String) -> Bool {
        let words = { (text: Substring) in text.matches(of: word).map { $0.output.lowercased().replacing("’", with: "'") } }
        let between: Set = ["no", "wait", "sorry", "actually", "rather", "correction", "i", "mean", "or", "make", "that", "it", "oh", "scratch"]
        guard new != said, let last = said.matches(of: announces).last else { return new == said }
        let wrong = words(said[..<last.range.lowerBound]), right = words(said[last.range.upperBound...]), new = words(new[...])
        guard let meant = right.first(where: { !between.contains($0) }), new.contains(meant),
              new.count * 3 >= wrong.count + right.count else { return false }
        // It is woven out of what came before the correction and what came after it. Each place is how much of both is used up.
        var places: Set = [[0, 0]]
        for word in new where !["a", "an", "the", "and"].contains(word) {
            places = Set(places.flatMap { place in
                [wrong[place[0]...].firstIndex(of: word).map { [$0 + 1, place[1]] }, right[place[1]...].firstIndex(of: word).map { [place[0], $0 + 1] }]
                    .compactMap { $0 }
            })
        }
        return !places.isEmpty
    }

    /// The key for a new line. In a chat Return sends, and where it does not, Shift changes nothing or little. `classes` are
    /// those of a field in a web page, or in an app that is made of web pages, as VS Code is with its terminal.
    /// shortcut: goes by the best known apps, ask the field itself once apps can tell.
    public static func newLine(in app: String, title: String, classes: [String] = []) -> String {
        let terminals = ["terminal", "iterm", "ghostty", "warp", "kitty", "alacritty", "wezterm"], app = app.lowercased()
        let documents = [".textedit", ".notes", ".word", ".excel", ".pages", ".numbers", ".keynote", ".powerpoint", ".mail", ".outlook", ".xcode", ".obsidian", "notion.id"]
        if terminals.contains(where: app.contains) || classes.contains(where: { $0.hasPrefix("xterm") }) { return "ctrl+j" }
        // In a table, Shift goes up instead of down.
        return documents.contains(where: app.hasSuffix) || title.contains(#/- Google (Docs|Sheets|Slides)/#) ? "return" : "shift+return"
    }
}

/// What a dictation has put in front of the caret, and how to change that.
public struct DictatedText: Sendable {
    /// `delete` stands in front of `kept`, and that in front of the caret. `type` comes in the place of `delete`.
    public struct Edit: Equatable, Sendable {
        public var delete = "", type = "", kept = ""
    }

    private var typed: [String] = []

    public init() {}

    public mutating func forget() { typed = [] }

    /// All that it has typed and that may still be there.
    public var all: String { typed.joined() }

    /// They are changed together from now on.
    public mutating func joinTheLastTwo() {
        guard typed.count > 1 else { return }
        typed.append(typed.suffix(2).joined())
        typed.removeSubrange(typed.count - 3..<typed.count - 1)
    }

    /// `before` is what stands in front of the caret, or nil when the field does not say. Without that it goes by what it has
    /// typed itself, and deletes only when `isUntouched`. `isInstead` puts the text in the place of the last one.
    public mutating func write(_ text: String, isInstead: Bool = false, before: String?, isUntouched: Bool = true) -> Edit {
        let before = known(before, isUntouched), old = isInstead ? typed.popLast() ?? "" : ""
        guard stands(old, before, isUntouched) else {
            // Somebody has changed it since. So only the words that are new come behind it.
            let new = Self.commonWords(old, text).map { String(text[$0.new...]) } ?? " " + text
            typed.append(new)
            return Edit(type: new)
        }
        var new = Self.fitted(text, behind: before.map { String($0.dropLast(old.count)) } ?? typed.joined())
        // There it can only delete from the end, and nobody wants to see a long text go for one comma.
        if before == nil { new = Self.keepingWords(of: old, in: new) }
        typed.append(new)
        let start = old.commonPrefix(with: new), a = old.dropFirst(start.count), b = new.dropFirst(start.count)
        let end = String(a.reversed()).commonPrefix(with: String(b.reversed())).count
        return Edit(delete: String(a.dropLast(end)), type: String(b.dropLast(end)), kept: String(a.suffix(end)))
    }

    /// Takes the last text away. Nil when it cannot be sure that it is still there.
    public mutating func takeBack(before: String?, isUntouched: Bool = true) -> Edit? {
        guard let last = typed.last, stands(last, known(before, isUntouched), isUntouched) else { return nil }
        typed.removeLast()
        return Edit(delete: last)
    }

    /// Code editors and others that draw their text themselves say that they are empty.
    private func known(_ before: String?, _ isUntouched: Bool) -> String? { before == "" && isUntouched && !typed.isEmpty ? nil : before }

    private func stands(_ last: String, _ before: String?, _ isUntouched: Bool) -> Bool {
        guard let before else { return isUntouched }
        // Of a long text only the last part is looked at.
        return before.count >= min(last.count, 500) && Self.areSame(before.suffix(last.count), last.suffix(before.count))
    }

    /// Some fields make other quotation marks and spaces of those that are typed.
    public static func areSame(_ a: some StringProtocol, _ b: some StringProtocol) -> Bool {
        func plain(_ letter: Character) -> Character {
            switch letter {
            case "’", "‘": "'"
            case "“", "”": "\""
            case "\u{A0}": " "
            default: letter
            }
        }
        return a.map(plain) == b.map(plain)
    }

    /// The new text, but with the old one as far as its words are the same.
    private static func keepingWords(of old: String, in new: String) -> String {
        commonWords(old, new).map { String(old[..<$0.old] + new[$0.new...]) } ?? new
    }

    /// Where the words end that both begin with. Nil without any.
    private static func commonWords(_ old: String, _ new: String) -> (old: String.Index, new: String.Index)? {
        func words(_ text: String) -> [(word: String, end: String.Index)] {
            text.matches(of: #/[\p{L}\p{N}'’]+/#).map { ($0.output.lowercased(), $0.range.upperBound) }
        }
        return zip(words(old), words(new)).prefix { $0.word == $1.word }.last.map { ($0.end, $1.end) }
    }

    /// With a space where one belongs, a capital letter where a sentence begins, and none in the middle of one.
    private static func fitted(_ text: String, behind before: String) -> String {
        guard text.first?.isWhitespace == false else { return text }
        let last = before.last { !$0.isWhitespace }, isNewLine = before.isEmpty || before.last!.isNewline
        let word = text.prefix { $0.isLetter }, rest = text.dropFirst(word.count)
        let isMiddle = !isNewLine && last.map { $0.isLetter || $0.isNumber || ",;-–—".contains($0) } == true
        let isStart = isNewLine || last.map(".?!".contains) == true
        let fitting = isMiddle && small.contains(word.lowercased()) ? word.lowercased() + rest : isStart ? word.prefix(1).uppercased() + word.dropFirst() + rest : text
        return isNewLine || before.last!.isWhitespace || "([{\"“‘/@#".contains(before.last!) ? fitting : " " + fitting
    }

    /// None of them is a name.
    private static let small = Dictation.articles.union([
        "and", "but", "or", "so", "because", "which", "who", "when", "where", "while", "if", "then", "to", "of", "in", "on", "at", "for", "from",
        "with", "by", "as", "is", "are", "was", "were", "it", "he", "she", "we", "they", "you", "not", "these", "those", "there", "after", "before",
    ])
}

private extension String {
    func trimmingEnd(where isUnwanted: (Character) -> Bool) -> String {
        var rest = self[...]
        while let last = rest.last, isUnwanted(last) { rest.removeLast() }
        return String(rest)
    }
}
