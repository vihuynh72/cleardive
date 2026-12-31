import Foundation

/// What a helper has answered: words for the quick model, and sometimes a text that it can put in as it is.
public struct Answer: Equatable, Sendable {
    public struct Text: Equatable, Sendable {
        public let words: String
        /// It is Markdown, and should arrive in a document with its headings, lists and tables.
        public let isFormatted: Bool

        public init(_ words: String, isFormatted: Bool = false) { (self.words, self.isFormatted) = (words, isFormatted) }
    }

    public let words: String
    public let text: Text?
    /// False when only the words are there, and the text is still being written.
    public private(set) var isWhole = true

    /// The words of an answer that has come as far as the mark before its text, so that the work can go on with them.
    init(beginning: some StringProtocol) {
        (words, text, isWhole) = (beginning.trimmingCharacters(in: .whitespacesAndNewlines), nil, false)
    }

    /// The text stands between a line `<<<` and a line `>>>`.
    public init(_ answer: String) {
        var lines = answer.components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: { $0.hasPrefix("<<<") }) else {
            (words, text) = (answer.trimmingCharacters(in: .whitespacesAndNewlines), nil)
            return
        }
        // Without an end it is the rest.
        let end = lines[(start + 1)...].lastIndex { $0.trimmingCharacters(in: .whitespaces) == ">>>" } ?? lines.endIndex
        var inside = lines[(start + 1)..<end]
        // Out of habit, a program often comes in a fence of its own.
        if inside.first?.hasPrefix("```") == true, inside.last == "```" { inside = inside.dropFirst().dropLast() }
        text = Text(inside.joined(separator: "\n"), isFormatted: lines[start].lowercased().contains("markdown"))
        lines.removeSubrange(start..<min(end + 1, lines.endIndex))
        words = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
