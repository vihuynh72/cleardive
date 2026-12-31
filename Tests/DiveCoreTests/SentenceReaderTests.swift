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

    @Test func aStopLeavesTheSentenceOpen() {
        #expect(read(["stop", "stop the", "Stop the music."]) == [.command(.stop), .unsure, .command(.playPause)])
        #expect(read(["stop", "Stop by the store."]) == [.command(.stop), .unknown])
    }

    @Test func startsAfreshAfterEachSentence() {
        var reader = SentenceReader()
        for _ in 1...2 {
            #expect(reader.hear("next tab", isOver: false) { _ in false } == .command(.nextTab))
            #expect(reader.hear("Next tab.", isOver: true) { _ in false } == .done)
        }
        #expect(reader.hear("What time is it?", isOver: true) { _ in false } == .unknown)
    }
}
