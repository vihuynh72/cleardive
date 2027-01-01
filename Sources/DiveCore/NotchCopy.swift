import CoreGraphics

/// What the notch says in one state: lines that fit, and where each of them stands. Heights are counted from the lower edge of
/// the closed notch, and widths from the left edge of the words.
public struct NotchCopy: Equatable, Sendable {
    /// The faces of the type, for whoever measures it.
    public enum Face: Sendable { case main, quiet, block, figure }

    /// An answer to press.
    public struct Answer: Equatable, Sendable {
        public let text: String
        /// As much of it as fits.
        public let label: String
        public let frame: CGRect, isPicked: Bool
    }

    /// Work that goes on by itself, or that has ended and was not seen yet.
    public struct Job: Equatable, Sendable {
        public let name: String
        /// What it is at, in a few words.
        public let now: String
        /// How many things are true already of those that have to be.
        public let done: Int, all: Int
        /// It does not get any further without the person.
        public let isStuck: Bool

        public init(name: String, now: String, done: Int, all: Int, isStuck: Bool = false) {
            (self.name, self.now, self.done, self.all, self.isStuck) = (name, now, done, all, isStuck)
        }
    }

    public struct Row: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// What it is about, and the same while it does not count.
            case main, grey
            /// More about it.
            case quiet
            case answers([Answer])
            case job(Job)
        }

        public let kind: Kind, text: String, width: CGFloat
        /// Where the letters stand, and for answers their upper edge.
        public let y: CGFloat
    }

    /// Beside the camera: the clock that runs since a time, a number that stands, or the one word for a known command.
    public enum Figure: Equatable, Sendable { case clock(since: Double), number(String), word(String) }

    public private(set) var rows: [Row] = []
    public private(set) var figure: Figure?
    /// Where the first typed line stands.
    public private(set) var field: CGFloat?
    /// How far the open notch reaches below the closed one.
    public private(set) var height: CGFloat = 0

    /// `jobs` are on show under the pointer, `hint` is what a click does there when it is not to talk, and `typed` is how many lines
    /// have been typed. `room` is how wide a line may be, by the measure of `width`.
    public init(_ state: NotchState, jobs: [Job] = [], hint: String? = nil, typed: Int = 0, isPointerOn: Bool = false, room: CGFloat,
                width: (String, Face) -> CGFloat) {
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
        /// In two rows at most. The others can still be said.
        func add(_ answers: [String], picked: String? = nil) {
            var rest = answers[...]
            for gap in [CGFloat(12), 8] where !rest.isEmpty {
                var row: [Answer] = [], x: CGFloat = 0
                y += gap
                while let text = rest.first {
                    let label = Self.shorten(text[...], room: room - 24) { width($0, .block) }, wide = width(label, .block).rounded() + 24
                    guard x == 0 || x + wide <= room else { break }
                    row.append(Answer(text: text, label: label, frame: CGRect(x: x, y: y, width: wide, height: 28), isPicked: text == picked))
                    x += wide + 8
                    rest.removeFirst()
                }
                rows.append(Row(kind: .answers(row), text: row.map(\.text).joined(separator: "|"), width: room, y: y))
                y += 28
                below = 12
            }
        }

        switch state {
        case .asleep: break
        // The card has its own words.
        case .setup: height = 90
        case .peek:
            add(hint ?? "Click to talk")
            for job in jobs {
                y += 19
                below = 13
                // The spaces in the count are drawn narrower than they are, and that is the gap before it.
                let taken = width(job.name, .quiet) + 8 + (job.all > 0 ? width("\(job.done) of \(job.all)", .figure) : 0)
                let now = Self.shorten(job.now[...], room: room - taken) { width($0, .quiet) }
                rows.append(Row(kind: .job(Job(name: job.name, now: now, done: job.done, all: job.all)), text: job.name, width: room, y: y))
            }
        case .halfway: add(hint ?? "Click to finish the setup")
        case .typing(let question, let answers, let why, let use):
            add(question, most: 3)
            if !why.isEmpty { add(why, .quiet, most: 3) }
            add(answers)
            if typed == 0 { add(use == .secret ? "Paste it here" : question.isEmpty ? "What should it do?" : "Type the answer", .grey) } else { y += y == 0 ? 21 : 22 }
            field = y
            y += CGFloat(max(typed, 1) - 1) * 22
            below = 14
        case .loading(let part):
            add("Almost ready")
            add("The speech models are loading", .quiet)
            figure = .number("\(Int(part * 100)) %")
        case .listening(let how, let such, _):
            add(how)
            add(such, .quiet)
        case .command(let word): figure = .word(word)
        case .thinking(let since, let model):
            if let model { add("Waiting for \(model)") }
            figure = .clock(since: since)
        case .working(let title, let part, let since):
            add(Self.tidy(title), most: 2)
            addQuiet(isPointerOn ? "Click to stop" : part)
            figure = .clock(since: since)
        case .paused(let title, let after, let isAsked):
            add(Self.tidy(title), .grey, most: 2)
            add(isAsked ? "macOS asks you something" : "Paused while you use the mouse", .quiet)
            figure = .number(Self.clock(after))
        case .asking(let question, let answers, let picked):
            add(question, most: 4)
            add(answers, picked: picked)
        case .did(let text, let proof, let took):
            add(Self.tidy(text), most: 5)
            addQuiet(proof)
            figure = took.map { .number(Self.took($0)) }
        case .began(let text):
            add(Self.tidy(text), most: 2)
            add("It goes on by itself, you can leave", .quiet)
        case .stopped(let after):
            add("Stopped")
            // A stop is about what is in front. Nobody shall believe that it has ended a night's work too, or lose one by it.
            if !jobs.isEmpty { addQuiet("Jobs go on. To end them: “stop the job”") }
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
