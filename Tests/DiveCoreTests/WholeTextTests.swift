import Synchronization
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
                      "tl;dr", "What's the total in this sheet?", "How much is that in total?", "Is there anything about loops in the presentation?", "What are the main points?", "Who wrote this essay?", "Does the email mention Friday?", "When is it due, according to the assignment?"])
    func isNeededToKnowWhatIsWritten(request: String) { #expect(WholeText.isNeeded(for: request)) }

    /// It takes time, so not for everything that has a page in it.
    @Test(arguments: ["Write an email to Sam", "Go to the next page", "Open the article", "What is the capital of Peru?", "Scroll down", "Delete this message", "Post it", ""])
    func isNotNeededForTheRest(request: String) { #expect(!WholeText.isNeeded(for: request)) }

    @Test func aShortTextComesWhole() {
        #expect(WholeText.excerpt(of: "\u{FFFC}Title\u{FFFC}\n\n  One   line \r\nTwo", for: "summarize") == "Title\nOne line\nTwo")
    }

    /// The numbers of a column are added up here, over all rows, however many of them fit.
    @Test func aSheetComesAsATable() {
        #expect(WholeText.excerpt(of: "Item\tPlanned\nBus\t$1,200\nFood\t300.50\n", for: "What's the total in this sheet?")
            == "1 | Item | Planned\n2 | Bus | $1,200\n3 | Food | 300.50\n(Counted in 3 rows) B (Planned): total 1500.5, average 750.25, from 300.5 to 1200, 2 numbers")
        let rows = (1...3000).map { "\(($0 == 2900 ? "Costumes" : "Thing \($0)"))\t\($0)" }
        let part = WholeText.excerpt(of: "Item\tSpent\n" + rows.joined(separator: "\n"), for: "What does the sheet say about costumes?")
        #expect(part.hasPrefix("1 | Item | Spent\n2 | Thing 1 | 1\n") && part.contains("\n2901 | Costumes | 2900\n") && part.count < 26_000)
        #expect(part.hasSuffix("\n(Counted in 3001 rows) B (Spent): total 4501500, average 1500.5, from 1 to 3000, 3000 numbers"))
    }

    /// Safari puts a Tab between the cells of a table in a page, also where one is empty.
    @Test func aTableInAPageKeepsItsColumns() {
        #expect(WholeText.excerpt(of: "Grades\n\u{FFFC}Student\tMidterm\tProject\t\nBea K.\t78\t91\t\u{FFFC}Message\nDana  L.\t64\t\tMessage\nEmil S.\t92\t97\tMessage\nPage 1 of 3", for: "What does the page say?")
            == "Grades\nStudent | Midterm | Project | \nBea K. | 78 | 91 | Message\nDana L. | 64 |  | Message\nEmil S. | 92 | 97 | Message\nPage 1 of 3\n(Counted in 4 rows) B (Midterm): total 234, average 78, from 64 to 92, 3 numbers\n(Counted in 4 rows) C (Project): total 188, average 94, from 91 to 97, 2 numbers")
    }

    /// What a sheet copies before any Cmd+A and after each one, as tried in a real one: from a cell in a table, from an empty cell, with two
    /// cells selected, while somebody writes in a cell, in the address bar, and when it takes too long.
    @Test(arguments: [(["x", "a\tb\nx\ty", "a\tb\nx\ty\n\t\nz\t"], "a\tb\nx\ty\n\t\nz\t", true, 3), (["\n", "a\tb\nx\ty"], "a\tb\nx\ty", true, 2), (["a\tb", "a\tb\nx\ty"], "a\tb\nx\ty", true, 2),
                      ([nil, "x"], nil, true, 0), (["docs.google.com/x"], nil, true, 1), (["x", "a\tb\nx\ty", nil], "a\tb\nx\ty", false, 2), (["x", nil], nil, false, 1)] as [([String?], String?, Bool, Int)])
    func copiesAWholeSheet(copies: [String?], text: String?, isBack: Bool, count: Int) async {
        let pressed = Mutex(0)
        let all = await WholeText.sheet { _ in pressed.withLock { copies[$0 % copies.count] } } selectAll: { pressed.withLock { $0 += 1 }; return true }
        #expect(all.text == text && all.isBack == isBack && pressed.withLock { $0 } == count)
    }

    @Test(arguments: [("https://docs.google.com/presentation/d/1jPu1GoistjUQtZAr-Elp0W_weH2gSa9Y3g/edit?slide=id.p#slide=id.p", "https://docs.google.com/presentation/d/1jPu1GoistjUQtZAr-Elp0W_weH2gSa9Y3g/htmlpresent"),
                      ("https://docs.google.com/presentation/u/1/d/1jPu1GoistjUQtZAr-Elp0W_weH2gSa9Y3g/view", "https://docs.google.com/presentation/u/1/d/1jPu1GoistjUQtZAr-Elp0W_weH2gSa9Y3g/htmlpresent"),
                      ("https://docs.google.com/presentation/d/1jPu1GoistjUQtZAr-Elp0W_weH2gSa9Y3g/htmlpresent", nil), ("https://docs.google.com/presentation/d/e/2PACX-1vQ/pub", nil),
                      ("https://docs.google.com/document/d/1jPu1GoistjUQtZAr-Elp0W_weH2gSa9Y3g/edit", nil), ("https://evil.com/https://docs.google.com/presentation/d/1jPu1GoistjUQtZAr-Elp0W_weH2gSa9Y3g/edit", nil)])
    func knowsWhereAllSlidesAre(address: String, other: String?) {
        let detour = WholeText.detour(from: address)
        #expect(other.map { detour?.contains(" at \($0): press cmd+t, ") == true } ?? (detour == nil))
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
