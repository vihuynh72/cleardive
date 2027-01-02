import Foundation

/// Reads the answer of a model while it is being written. Every line is one step.
public struct StepReader: Sendable {
    public struct Line: Equatable, Sendable {
        /// As the model wrote it.
        public let text: String
        /// Nil when the line cannot be read. What follows may rely on it, so the plan ends there.
        public let step: Step?
        /// It comes after a text to type that had no end, and may be more of it.
        var isRest = false
        /// Whether it only talks about the work. See `isTalk`.
        var isTalk: Bool { step == nil && !isRest && StepReader.isTalk(text) }
    }

    /// The start of a line that is not over yet.
    private var rest = ""
    /// A text to type had no end. What follows may be more of it, and must not be taken for steps.
    private var isCutOff = false

    public init() {}

    /// Takes the next piece of the answer and gives back the lines that are complete with it.
    /// Half a line never counts, because a step runs the moment it is read, and "click #1" may become "click #12".
    public mutating func read(_ chunk: String) -> [Line] {
        rest += chunk
        var lines = rest.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
        rest = String(lines.removeLast())
        return lines.compactMap(Self.line).map { line in
            defer { isCutOff = isCutOff || Self.isCutOff(line) }
            return isCutOff ? Line(text: line.text, step: nil, isRest: true) : line
        }
    }

    /// What has arrived of a text to type while its line is still being written, as far as that cannot change any more.
    /// Nil for every other line.
    public var typing: String? {
        guard !isCutOff else { return nil }
        let line = Self.withoutBullet(rest.drop(while: \.isWhitespace)), verb = line.prefix { !$0.isWhitespace }
        guard verb.lowercased() == "type" else { return nil }
        // The last sign can be the first half of another one.
        var text = line.dropFirst(verb.count).drop(while: \.isWhitespace).dropLast()
        // Only the letter after "\\t" tells whether that is a Tab.
        if let sign = text.lastIndex(of: "\\"), text[sign...].dropFirst().allSatisfy(\.isLetter) { text = text[..<sign] }
        if text.reversed().prefix(while: { $0 == "\\" }).count % 2 == 1 { text = text.dropLast() }
        return Self.typed(text)?.text
    }

    /// Gives back the last line, which has no end of its own. Only for an answer that has arrived whole.
    public mutating func finish() -> [Line] { read("\n") }

    /// Whether a line that is no step only talks about the work, as in "The page is still loading, so I'll look again." An order such
    /// as "Press return." was meant as a step, and what follows it may rely on it.
    static func isTalk(_ line: String) -> Bool {
        let words = line.lowercased().split(whereSeparator: \.isWhitespace)
        return words.count > 2 && talk.contains(words[0].filter { $0.isLetter || $0 == "'" || $0 == "’" }.replacing("’", with: "'"))
    }

    private static let talk: Set = ["the", "this", "that", "these", "there", "it", "it's", "its", "i", "i'm", "i'll", "i've", "i'd", "we", "we're", "since", "because", "okay", "ok",
                                    "sure", "great", "good", "perfect", "alright", "looks", "still", "my", "your", "let", "let's"]

    // MARK: - Lines

    private static func line(_ raw: Substring) -> Line? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        let isFence = text.hasPrefix("```") && text.dropFirst(3).allSatisfy(\.isLetter)
        return text.isEmpty || isFence ? nil : Line(text: text, step: step(in: withoutBullet(text[...])))
    }

    /// Whether the line begins a text to type and does not end it.
    private static func isCutOff(_ line: Line) -> Bool {
        guard case .type = line.step else { return false }
        return typed(withoutBullet(line.text[...]).drop { !$0.isWhitespace }.drop(while: \.isWhitespace))?.isClosed == false
    }

    private static func withoutBullet(_ line: Substring) -> Substring {
        let mark = line.prefix { !$0.isWhitespace }
        let isNumber = mark.count > 1 && mark.dropLast().allSatisfy(\.isNumber) && ".)".contains(mark.last!)
        guard isNumber || ["-", "*", "•"].contains(mark) else { return line }
        return line.dropFirst(mark.count).drop(while: \.isWhitespace)
    }

    private static func step(in line: Substring) -> Step? {
        // What comes after a tab is a comment.
        let written = line.prefix { $0 != "\t" }
        let verb = written.prefix { !$0.isWhitespace }
        let text = written.dropFirst(verb.count).trimmingCharacters(in: .whitespaces)
        let words = withoutStop(text).replacingOccurrences(of: ", ", with: ",").split(separator: " ")
        switch withoutStop(verb.lowercased()) {
        case "click":
            guard (1...2).contains(words.count), let held = words.count == 1 ? [] : Modifiers(words[1]) else { return nil }
            return target(words[0]).map { .click($0, holding: held) }
        case "double": return words.count == 1 ? target(words[0]).map { .click($0, count: 2) } : nil
        case "right": return words.count == 1 ? target(words[0]).map { .click($0, button: .right) } : nil
        case "choose":
            let name = written.dropFirst(verb.count).trimmingCharacters(in: quotes)
            // What has a number is in the list already.
            if name.hasPrefix("#") { return target(name[...]).map { .click($0) } }
            return name.isEmpty ? nil : .choose(name)
        case "menu":
            let path = written.dropFirst(verb.count).split(separator: ">").map { $0.trimmingCharacters(in: quotes) }.filter { !$0.isEmpty }
            return path.isEmpty ? nil : .menu(path)
        case "again": return Int(withoutStop(text)).flatMap { (1...1000).contains($0) ? .again($0) : nil }
        case "drag":
            guard words.count == 2, let start = target(words[0]), let end = target(words[1]) else { return nil }
            return .drag(start, end)
        // Text may hold a tab, so it is read from the whole line.
        case "type": return typed(line.dropFirst(verb.count).drop(while: \.isWhitespace)).map { .type($0.text) }
        // The full stop is a key too, as in "cmd+.".
        case "key": return ((try? KeyChord(text)) ?? (try? KeyChord(withoutStop(text)))).map { .key($0) }
        case "scroll": return scroll(words)
        // An address can end in a full stop, a name does not.
        case "open" where !text.isEmpty: return .open(text.contains("/") ? text : withoutStop(text))
        case "window": return Command.Place(rawValue: withoutStop(text).lowercased()).map { .window($0) }
        case "careful": return .careful(withoutStop(text))
        case "look" where text.isEmpty: return .look
        case "read" where text.isEmpty: return .read
        case "say" where !text.isEmpty: return .say(text)
        case "aloud" where !text.isEmpty: return .aloud(text.replacing("\\n", with: "\n"))
        case "ask":
            let parts = text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return parts.first.map { .ask($0, Array(parts.dropFirst())) }
        case "done": return .done(text)
        case "ignore" where text.isEmpty: return .ignore
        case "dictate" where text.isEmpty: return .dictate
        case "heard" where !text.isEmpty: return .heard(text)
        case "learn" where !text.isEmpty: return .learn(withoutStop(text))
        case "think" where text.lowercased().hasPrefix("hard "): return .consult(.thinker(.high), String(text.dropFirst(5)))
        case "think" where !text.isEmpty: return .consult(.thinker(), text)
        case "hands" where !text.isEmpty: return .hands(text)
        case "level": return Level(text).map { .level($0) }
        case "note" where !text.isEmpty: return .note(text)
        case "find" where !text.isEmpty: return .consult(.finder, text)
        case "weather" where !text.isEmpty, "rate" where !text.isEmpty: return .consult(.almanac, "\(verb.lowercased()) \(withoutStop(text))")
        case "remember" where !text.isEmpty: return .remember(withoutStop(text))
        case "paste" where text.isEmpty: return .paste()
        case "save" where !text.isEmpty: return .save(withoutStop(text))
        case "remind":
            let parts = text.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count > 1 else { return text.isEmpty ? nil : .remind(withoutStop(text)) }
            let time = time(parts[0])
            guard !parts[1].isEmpty, parts[0].isEmpty || time != nil else { return nil }
            return .remind(parts[1], at: time, list: parts.count > 2 && !parts[2].isEmpty ? withoutStop(parts[2]) : nil)
        case "work":
            let parts = text.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            return .work(project: parts[0], wish: parts[1])
        default: return nil
        }
    }

    private static func withoutStop(_ text: String) -> String {
        text.hasSuffix(".") ? String(text.dropLast()) : text
    }

    // MARK: - Parts

    /// "2027-03-04 09:00", or only the day.
    private static func time(_ text: String) -> DateComponents? {
        guard let parts = text.wholeMatch(of: #/(\d{4})-(\d\d?)-(\d\d?)(?:[ T](\d\d?):(\d\d))?/#)?.output else { return nil }
        let time = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: .current, year: Int(parts.1), month: Int(parts.2), day: Int(parts.3),
                                  hour: parts.4.flatMap { Int($0) }, minute: parts.5.flatMap { Int($0) })
        return time.isValidDate ? time : nil
    }

    /// "#12", "12" or "640,400".
    private static func target(_ word: Substring) -> Step.Target? {
        if let number = Int(word.hasPrefix("#") ? word.dropFirst() : word) { return number > 0 ? .control(number) : nil }
        let place = word.split(separator: ",", omittingEmptySubsequences: false).map { Int($0) }
        guard place.count == 2, let x = place[0], let y = place[1], x >= 0, y >= 0 else { return nil }
        return .place(x: x, y: y)
    }

    private static func scroll(_ words: [Substring]) -> Step? {
        // Nobody scrolls by hundreds of notches. Such a number was meant in pixels.
        guard (2...3).contains(words.count), let direction = Command.Direction(rawValue: words[0].lowercased()),
              let amount = Int(words[1]), (1...100).contains(amount) else { return nil }
        guard words.count == 3 else { return .scroll(direction, amount: amount) }
        return target(words[2]).map { .scroll(direction, amount: amount, at: $0) }
    }

    private static let quotes = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"“”"))
    /// A model can forget to double the backslash of these. As a Tab, "\\theta" would leave the field in the middle of an answer.
    private static let math: Set = ["nabla", "neq", "notin", "tan", "tanh", "tau", "text", "textbf", "textit", "textrm", "texttt", "tfrac", "therefore", "theta", "tilde", "times",
                                    "title", "to", "top", "triangle"]
    private static let escapes: [Character: Character] = ["n": "\n", "t": "\t", "\"": "\"", "\\": "\\"]

    /// What stands between the quotes, character for character, and whether there was a second quote.
    /// Nil when more comes after it, because then it is not clear where the text ends.
    private static func typed(_ text: Substring) -> (text: String, isClosed: Bool)? {
        guard let opening = text.first, "\"“".contains(opening) else { return nil }
        let closings = opening == "“" ? "”\"" : "\""
        var rest = text.dropFirst(), typed = ""
        while let next = rest.popFirst() {
            if next == "\\", let escaped = rest.first.flatMap({ escapes[$0] }), !math.contains(String(rest.prefix(while: \.isLetter))) {
                typed.append(escaped)
                rest.removeFirst()
            } else if closings.contains(next) {
                return rest.isEmpty || rest.first == "\t" ? (typed, true) : nil
            } else {
                typed.append(next)
            }
        }
        return (typed, false)
    }
}
