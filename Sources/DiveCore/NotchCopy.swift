import CoreGraphics

/// What the notch says in one state, broken into lines that fit.
public struct NotchCopy: Equatable, Sendable {
    public enum Look: Sendable {
        case plain
        /// Our own labels, and what is no longer the point.
        case quiet
        /// What was done. It stands on the accent colour.
        case done
    }

    /// Says how it ended when there is no accent colour behind the words.
    public enum Mark: Sendable {
        /// After words that were not understood.
        case question
        /// Before something that went wrong.
        case trouble
        /// After a stop.
        case stop
        /// After an answer that is too long to stand on the accent colour.
        case end
    }

    public struct Line: Equatable, Sendable {
        public let text: String
        public let look: Look
        public let width: CGFloat
    }

    public private(set) var lines: [Line] = []
    public private(set) var mark: Mark?
    /// The cursor stands behind the last line while there is more to come.
    public private(set) var hasCursor = false

    /// `earlier` are the states before this one, oldest first. `news` is how the work stands that goes on by itself. `room` is
    /// how wide a line may be, by the measure of `width`.
    public init(_ state: NotchState, after earlier: [NotchState] = [], news: [String] = [], room: CGFloat, width: (String) -> CGFloat) {
        func lines(_ text: String, _ look: Look = .plain, most: Int = 1) -> [Line] {
            Self.wrap(text, room: room, most: most, width: width).map { Line(text: $0, look: look, width: width($0)) }
        }
        switch state {
        case .asleep, .setup, .listening, .loading(1): break
        case .peek: self.lines = lines("Click to talk") + lines("Right-click to type", .quiet) + news.flatMap { lines($0) }
        case .halfway: self.lines = lines("Click to finish the setup")
        case .typing(""): self.lines = lines("Type, then press Return", .quiet)
        case .typing(let question): self.lines = lines(question, .quiet, most: 3)
        case .loading: self.lines = lines("Getting ready to listen", .quiet)
        case .working(let request, ""):
            self.lines = lines(request, most: 3)
            hasCursor = !request.isEmpty
        case .working(let request, let step):
            self.lines = lines(request, .quiet) + lines(step)
            hasCursor = true
        case .did(let what):
            let answer = lines(what, most: 5), request = Self.request(in: earlier).map { lines($0, .quiet) } ?? []
            self.lines = request + (answer.count == 1 ? lines(what, .done) : answer)
            mark = answer.count == 1 ? nil : .end
        case .stopped:
            self.lines = lines("Stopped")
            mark = .stop
        case .missed(let words):
            self.lines = lines(words.trimmingSuffix(while: { "?.".contains($0) }), .quiet, most: 2)
            mark = .question
        case .steppedBack: self.lines = lines("Your turn") + lines("I go on when you pause", .quiet)
        case .asking(let question):
            self.lines = lines(question, most: 4)
            hasCursor = true
        case .reading(let say, let heard, _): self.lines = lines(say) + lines(heard.isEmpty ? "Read it aloud" : heard, .quiet)
        case .trouble(let why):
            // First what is wrong, then what to do about it.
            let end = why.firstRange(of: ". ").map { why.index(after: $0.lowerBound) } ?? why.endIndex
            self.lines = lines(String(why[..<end]), most: 3) + lines(String(why[end...]), .quiet, most: 3)
            mark = .trouble
        }
    }

    /// The request that the AI was working on until now, so that its answer can stand under it.
    private static func request(in earlier: [NotchState]) -> String? {
        for state in earlier.reversed() {
            switch state {
            case .working(let request, _): return request
            case .steppedBack, .asking: continue
            default: return nil
            }
        }
        return nil
    }

    /// At most `most` lines. What does not fit ends in an ellipsis.
    static func wrap(_ text: String, room: CGFloat, most: Int, width: (String) -> CGFloat) -> [String] {
        var lines: [String] = []
        for word in text.split(whereSeparator: \.isWhitespace) {
            if let last = lines.last, width("\(last) \(word)") <= room {
                lines[lines.count - 1] = "\(last) \(word)"
            } else if lines.count < most {
                lines.append(width(String(word)) <= room ? String(word) : shorten(word, room: room, width: width))
            } else {
                lines[most - 1] = shorten(lines[most - 1][...], room: room, width: width)
                break
            }
        }
        return lines
    }

    /// Ends in an ellipsis: after a whole word where there is one, or in the middle of a word that is too long by itself.
    private static func shorten(_ line: Substring, room: CGFloat, width: (String) -> CGFloat) -> String {
        var rest = line
        while !rest.isEmpty, width("\(rest)…") > room {
            if let space = rest.lastIndex(of: " ") { rest = rest[..<space] } else { rest.removeLast() }
        }
        return rest.hasSuffix("…") ? String(rest) : rest.trimmingSuffix(while: { ",;:.".contains($0) }) + "…"
    }
}

private extension StringProtocol {
    func trimmingSuffix(while isUnwanted: (Character) -> Bool) -> String {
        var rest = self[...]
        while let last = rest.last, isUnwanted(last) { rest.removeLast() }
        return String(rest)
    }
}
