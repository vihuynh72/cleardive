import Testing
@testable import DiveCore

@Suite struct SentenceReaderTests {
    private func read(_ sentence: [String]) -> [SentenceReader.Reading] {
        var reader = SentenceReader()
        return sentence.indices.map { i in
            reader.hear(sentence[i], isOver: i == sentence.count - 1) { $0 == "Safari" }
        }
    }

    @Test func waitsForTheEndUnlessItIsSafe() {
        #expect(read(["scroll", "scroll down", "Scroll down."]) == [.unsure, .unsure, .command(.scroll(.down, .normal))])
        #expect(read(["open", "Open Safari."]) == [.unsure, .command(.open("Safari"))])
    }

    @Test func carriesOutASentenceOnlyOnce() {
        #expect(read(["next", "next tab", "next tab please", "Next tab, please."]) == [.unsure, .command(.nextTab), .done, .done])
    }

    @Test func whatFollowsACommandIsNotLost() {
        #expect(read(["scroll down a bit", "scroll down a bit and open", "Scroll down a bit and open the second story."])
            == [.command(.scroll(.down, .bit)), .done, .rest("and open the second story.")])
        #expect(read(["next tab", "Next tab now, thank you."]) == [.command(.nextTab), .done])
    }

    @Test func aStopLeavesTheSentenceOpen() {
        #expect(read(["stop", "stop the", "Stop the music."]) == [.command(.stop), .unsure, .command(.playPause)])
        #expect(read(["stop", "Stop by the store."]) == [.command(.stop), .unknown])
    }

    @Test func onlyAStopCountsWhenARequestGoesOn() {
        func goOn(_ words: String..., whole: String) -> [SentenceReader.Reading] {
            var reader = SentenceReader()
            reader.goOn()
            return words.map { reader.hear($0, isOver: false) { _ in false } } + [reader.hear(whole, isOver: true) { _ in false }]
        }
        #expect(goOn("stop", "Stop.", whole: "Open the top story. Stop.") == [.command(.stop), .done, .done])
        // It was no stop after all, so the request counts as a whole.
        #expect(goOn("stop", "stop by the store", whole: "Go home. Stop by the store.") == [.command(.stop), .unsure, .unknown])
        #expect(goOn("next tab", whole: "Next tab.") == [.unsure, .unknown])
    }

    @Test func startsAfreshAfterEachSentence() {
        var reader = SentenceReader()
        for _ in 1...2 {
            #expect(reader.hear("next tab", isOver: false) { _ in false } == .command(.nextTab))
            #expect(reader.hear("Next tab.", isOver: true) { _ in false } == .done)
        }
        #expect(reader.hear("What time is it?", isOver: true) { _ in false } == .unknown)
    }

    @Test func knowsWhatCanHaveBeenTheSameWords() {
        for (one, two) in [("Hopefinder", "Open Finder"), ("Fauster", "Faster"), ("Go to nodes.", "Go to Notes")] {
            #expect(SentenceReader.areAlike(one, two), "\(one), \(two)")
        }
        #expect(!SentenceReader.areAlike("Open tackle men no ep tech story", "Open the App Store"))
        #expect(!SentenceReader.areAlike("Play", ""))
    }

    @Test func comparesWordsOnly() {
        #expect(SentenceReader.areSame("open vs code", "Open VS Code."))
        #expect(SentenceReader.areSame("open vs code", "Okay, open VS Code, please."))
        #expect(!SentenceReader.areSame("open vs code", "Open VS Code and Safari"))
        #expect(!SentenceReader.areSame("open vs code", "No, open VS Code."))
    }
}
