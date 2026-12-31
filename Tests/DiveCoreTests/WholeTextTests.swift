import Testing
@testable import DiveCore

@Suite struct KeyWordsTests {
    @Test(arguments: [("paper", "two papers"), ("papers", "a paper"), ("notes", "a note"), ("files", "one file"), ("pages", "the page"), ("letter", "letters"),
                      ("judges", "judging"), ("running", "a run"), ("boxes", "a box"), ("cars", "a car"), ("car", "cars"), ("database", "databases"), ("planned", "a plan")])
    func findsOtherForms(word: String, text: String) { #expect(KeyWords.has(word, in: text)) }

    @Test(arguments: [("notes", "this is not it"), ("letter", "let me go"), ("car", "take care"), ("paper", "a pap"), ("names", "nam")])
    func findsNothingElse(word: String, text: String) { #expect(!KeyWords.has(word, in: text)) }

    @Test func keepsWhatASentenceIsAbout() {
        #expect(KeyWords.of("What's in O'Brien's notes on the red car, and don't you know it?") == ["brien", "notes", "red", "car"])
    }
}

@Suite struct WholeTextTests {
    @Test(arguments: ["Summarize this for me", "Give me a summary", "Okay, translate this please", "explain this to me", "Read me the question", "What does the article say about bees?",
                      "tl;dr", "What are the main points?", "Who wrote this essay?", "Does the email mention Friday?", "When is it due, according to the assignment?"])
    func isNeededToKnowWhatIsWritten(request: String) { #expect(WholeText.isNeeded(for: request)) }

    /// It takes time, so not for everything that has a page in it.
    @Test(arguments: ["Write an email to Sam", "Go to the next page", "Open the article", "What is the capital of Peru?", "Scroll down", "Delete this message", "Post it", ""])
    func isNotNeededForTheRest(request: String) { #expect(!WholeText.isNeeded(for: request)) }

    @Test func aShortTextComesWhole() {
        #expect(WholeText.excerpt(of: "\u{FFFC}Title\u{FFFC}\n\n  One   line \r\nTwo", for: "summarize") == "Title\nOne line\nTwo")
    }

    /// A browser can put all of it into one line.
    @Test func aLongLineIsTakenApart() {
        let page = (0..<400).map { "Sentence \($0) is here for no reason at all.\($0 % 3 == 0 ? "" : " ")" }.joined() + "It is due on Friday."
        let whole = WholeText.excerpt(of: page, for: "When is it due?")
        #expect(whole.hasSuffix("It is due on Friday.") && whole.filter { !$0.isWhitespace } == page.filter { !$0.isWhitespace })
        #expect(whole.split(separator: "\n").allSatisfy { $0.count <= 600 && $0.hasSuffix(".") })
        #expect(WholeText.excerpt(of: String(repeating: "x", count: 1500), for: "read this").split(separator: "\n").map(\.count) == [600, 600, 300])
        let long = String(repeating: page, count: 4) + "The teacher is Lindqvist."
        #expect(WholeText.excerpt(of: long, for: "What does the page say about Lindqvist?").hasSuffix("The teacher is Lindqvist."))
    }

    /// Of a long one the beginning, and what the request is about, with the line before it and two after it.
    @Test func aLongTextIsCutToWhatMatters() {
        var lines = (0..<3000).map { "Line \($0) about nothing much" }
        lines[2500] = "The surgeon took the photograph"
        lines[2900] = "Another photographer came"
        let part = WholeText.excerpt(of: lines.joined(separator: "\n"), for: "What does the article say about the surgeon's photograph?")
        #expect(part.count < 26_000 && part.hasPrefix("Line 0 about nothing much\nLine 1 "))
        #expect(part.contains("\n(…)\nLine 2499 about nothing much\nThe surgeon took the photograph\nLine 2501 about nothing much\nLine 2502 about nothing much\n(…)\n"))
        #expect(part.contains("Another photographer came\n") && part.hasSuffix("\n(…)"))
        // A summary needs more of it, and has no words to look for.
        let whole = WholeText.excerpt(of: lines.joined(separator: "\n"), for: "Summarize this article")
        #expect((55_000...70_000).contains(whole.count) && !whole.contains("surgeon"))
    }
}
