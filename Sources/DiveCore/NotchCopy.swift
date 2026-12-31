import CoreGraphics

/// What the notch says in one state: lines that fit, and where each of them stands. Heights are counted from the lower edge of
/// the closed notch, and widths from the left edge of the words.
public struct NotchCopy: Equatable, Sendable {
    /// The faces of the type, for whoever measures it.
    public enum Face: Sendable { case main, quiet }

    public struct Row: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// What it is about, and the same while it does not count.
            case main, grey
            /// More about it.
            case quiet
        }

        public let kind: Kind, text: String, width: CGFloat
        /// Where the letters stand.
        public let y: CGFloat
    }

    /// Beside the camera: the clock that runs since a time, or a number that stands.
    public enum Figure: Equatable, Sendable { case clock(since: Double), number(String) }

    public private(set) var rows: [Row] = []
    public private(set) var figure: Figure?
    /// How far the open notch reaches below the closed one.
    public private(set) var height: CGFloat = 0

    /// `news` is how the work stands that goes on by itself. `room` is how wide a line may be, by the measure of `width`.
    public init(_ state: NotchState, news: [String] = [], room: CGFloat, width: (String, Face) -> CGFloat) {
        var y: CGFloat = 0, below: CGFloat = 0
        func add(_ text: String, _ kind: Row.Kind = .main, most: Int = 1) {
            let isQuiet = kind == .quiet
            for line in Self.wrap(text, room: room, most: most, width: { width($0, isQuiet ? .quiet : .main) }) {
                y += isQuiet ? 19 : y == 0 ? 21 : 22
                below = isQuiet ? 13 : 14
                rows.append(Row(kind: kind, text: line, width: width(line, isQuiet ? .quiet : .main), y: y))
            }
        }
        /// Two sentences stand on two lines.
        func addQuiet(_ text: String) {
            for part in width(text, .quiet) <= room ? [text] : Self.sentences(in: text) {
                add(part, .quiet, most: 3 - rows.count { $0.kind == .quiet })
            }
        }

        switch state {
        case .asleep: break
        // The card has its own words.
        case .setup: height = 90
        case .peek:
            add("Click to talk")
            add("Right-click to type", .quiet)
            for line in news { add(line, .quiet) }
        case .halfway: add("Click to finish the setup")
        case .typing(let question):
            if question.isEmpty { add("Type, then press Return", .quiet) } else { add(question, most: 3) }
            // The field.
            y += 3 * 22
            below = 14
        case .loading(let part):
            add("Almost ready")
            add("The speech models are loading", .quiet)
            figure = .number("\(Int(part * 100)) %")
        case .listening(let how, let such, _):
            add(how)
            add(such, .quiet)
        case .thinking(let since, let model):
            if let model { add("Waiting for \(model)") }
            figure = .clock(since: since)
        case .working(let title, let since):
            add(Self.tidy(title), most: 2)
            figure = .clock(since: since)
        case .paused(let title, let after):
            add(Self.tidy(title), .grey, most: 2)
            add("Paused while you use the mouse", .quiet)
            figure = .number(Self.clock(after))
        case .asking(let question): add(question, most: 4)
        case .did(let text, let proof, let took):
            add(Self.tidy(text), most: 5)
            addQuiet(proof)
            figure = took.map { .number(Self.took($0)) }
        case .stopped(let after):
            add("Stopped")
            figure = after.map { .number(Self.took($0)) }
        case .missed(let words): add(words.trimmingSuffix { "?.".contains($0) }, .grey, most: 2)
        case .reading(let say, let heard, let progress):
            add(say, most: 2)
            add(heard.isEmpty ? "Read it aloud" : heard, .quiet)
            figure = .number(progress)
        case .trouble(let why, let after):
            let parts = Self.sentences(in: why)
            add(Self.tidy(parts.first ?? ""), most: 3)
            addQuiet(Self.tidy(parts.dropFirst().joined(separator: " ")))
            figure = after.map { .number(Self.took($0)) }
        }
        if y > 0 { height = y + below }
    }

    // MARK: Numbers

    /// "12 s", "1:04" or "2 h 10", and nothing in the first second.
    public static func clock(_ seconds: Double) -> String {
        let all = Int(seconds)
        func pair(_ large: Int, _ sign: String, _ small: Int) -> String { "\(large)\(sign)\(small < 10 ? "0" : "")\(small)" }
        return switch all {
        case ..<1: ""
        case ..<60: "\(all) s"
        case ..<3600: pair(all / 60, ":", all % 60)
        default: pair(all / 3600, " h ", all / 60 % 60)
        }
    }

    /// The same for what is over, with tenths where it took less than ten seconds.
    public static func took(_ seconds: Double) -> String { seconds < 9.95 ? "\((seconds * 10).rounded() / 10) s" : clock(seconds) }

    // MARK: Words

    private static func sentences(in text: String) -> [String] {
        let parts = text.split(separator: ". ")
        return parts.enumerated().map { $0 < parts.count - 1 ? "\($1)." : String($1) }
    }

    /// A sentence that stands alone has no full stop, unless it ends with one like "9 p.m.".
    private static func tidy(_ text: String) -> String {
        guard text.hasSuffix("."), !text.contains(". "), text.split(separator: " ").last?.dropLast().contains(".") == false else { return text }
        return String(text.dropLast())
    }

    /// At most `most` lines, and as narrow as that many lines allow, so that no word stands alone on the last one.
    static func wrap(_ text: String, room: CGFloat, most: Int, width: (String) -> CGFloat) -> [String] {
        var best = fill(text, room: room, most: most, width: width)
        guard best.count > 1 else { return best }
        for narrow in stride(from: room - 6, through: room * 0.55, by: -6) {
            let next = fill(text, room: narrow, most: best.count, width: width)
            guard next.count == best.count, next.joined(separator: " ") == best.joined(separator: " ") else { break }
            best = next
        }
        return best
    }

    /// Fills one line after the other. What does not fit ends in an ellipsis.
    private static func fill(_ text: String, room: CGFloat, most: Int, width: (String) -> CGFloat) -> [String] {
        var lines: [String] = []
        for word in text.split(whereSeparator: \.isWhitespace) {
            if let last = lines.last, width("\(last) \(word)") <= room {
                lines[lines.count - 1] = "\(last) \(word)"
            } else if lines.count < most {
                lines.append(shorten(word, room: room, width: width))
            } else {
                if let last = lines.popLast() { lines.append(shorten("\(last) \(word)", room: room, width: width)) }
                break
            }
        }
        return lines
    }

    /// What does not fit ends in an ellipsis: after a whole word where there is one, or in the middle of a word that is too long
    /// by itself.
    private static func shorten(_ line: Substring, room: CGFloat, width: (String) -> CGFloat) -> String {
        guard width(String(line)) > room else { return String(line) }
        var rest = line
        while !rest.isEmpty, width("\(rest)…") > room {
            if let space = rest.lastIndex(of: " ") { rest = rest[..<space] } else { rest.removeLast() }
        }
        return rest.trimmingSuffix { ",;:.…".contains($0) } + "…"
    }
}

private extension StringProtocol {
    func trimmingSuffix(while isUnwanted: (Character) -> Bool) -> String {
        var rest = self[...]
        while let last = rest.last, isUnwanted(last) { rest.removeLast() }
        return String(rest)
    }
}
