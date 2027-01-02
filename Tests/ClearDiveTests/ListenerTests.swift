import DiveCore
import Foundation
import Synchronization
import Testing
@testable import ClearDive

/// The listener with pretend recognizers, which understand four words for each second of voice.
@MainActor @Suite struct ListenerTests {
    private struct FourWordsASecond: Hearing {
        let words: [Substring]
        func areThere(in folder: URL) -> Bool { true }
        func load(from folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws {}
        func glance(_ sound: [Float]) async throws -> String {
            words.prefix(sound.count { abs($0) > 0.05 } / 4000).joined(separator: " ")
        }
        func read(_ sound: [Float], asText: Bool) async throws -> Heard { Heard(text: try await glance(sound), other: "") }
        func loadGlance(from folder: URL) async throws {}
        func rest(keepsGlance: Bool) async {}
    }

    /// Plays seconds of voice and silence in turns, and of a noise without words for less than none, in pieces as the microphone sends them, and returns what comes of it.
    private func play(_ words: String, _ seconds: Double..., joins: Bool = true, asleep: Bool = false, isUnderway: Bool = true,
                      isOver: @escaping @MainActor (String) -> Bool = { _ in false }) async -> (events: [ListenerEvent], asked: [String]) {
        await play(words, list: seconds, joins: joins, asleep: asleep, isUnderway: isUnderway, isOver: isOver)
    }

    private func play(_ words: String, list seconds: [Double], joins: Bool = true, asleep: Bool = false, isUnderway: Bool = true,
                      isOver: @escaping @MainActor (String) -> Bool = { _ in false }) async -> (events: [ListenerEvent], asked: [String]) {
        var asked: [String] = []
        let listener = Listener(parts: .init(ears: FourWordsASecond(words: words.split(separator: " "))), isUnderway: { isUnderway }) { heard, _, _ in
            asked.append(heard.text)
            return isOver(heard.text)
        }
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        var sound = [Float](repeating: 0.0005, count: 16_000)
        for (i, part) in seconds.enumerated() {
            let loud: Float = i % 2 == 1 ? 0.0005 : part < 0 ? 0.03 : 0.1
            sound += [Float](repeating: loud, count: Int(abs(part) * 16_000)).enumerated().map { $0 % 2 == 0 ? $1 : -$1 }
        }
        for start in stride(from: 0, to: sound.count, by: 171) { feed.yield(Array(sound[start..<min(start + 171, sound.count)])) }
        feed.finish()
        await listener.listen(to: audio, in: 0, joins: joins, asleep: asleep)
        var events: [ListenerEvent] = []
        let reading = Task { for await event in listener.events { events.append(event) } }
        try? await Task.sleep(for: .milliseconds(50))
        reading.cancel()
        await reading.value
        return (events, asked)
    }

    private func said(_ events: [ListenerEvent]) -> [String] {
        events.compactMap { if case .said(let heard, _, let isMore) = $0 { (isMore ? "... " : "") + heard.text } else { nil } }
    }

    @Test func aKnownCommandIsOverAtTheFirstPause() async throws {
        let (events, asked) = await play("Scroll down", 0.5, 0.4) { $0 == "Scroll down" }
        #expect(events.first == .open && said(events) == ["Scroll down"] && asked == ["Scroll down"])
        guard case .said(_, let sound, _)? = events.last else { Issue.record("nothing was said"); return }
        // The moment before the voice, the voice, and no more silence than it takes to know.
        #expect((0.3 + 0.5 + 0.24...0.3 + 0.5 + 0.36).contains(Double(sound.count) / 16_000))
    }

    @Test func aLongSentenceIsLookedAtLessOften() async {
        let words = (1...60).map(String.init), (events, _) = await play(words.joined(separator: " "), 12, 2)
        let counts = events.compactMap { if case .hearing(let text) = $0 { text.split(separator: " ").count } else { nil } }
        // As long as it can be a command, every word is there when it has been said. After that two can come at once.
        #expect(Array(counts.prefix(14)) == Array(1...14) && counts.count < 44, "\(counts)")
        #expect(said(events).map { $0.split(separator: " ").count } == [47])
    }

    @Test func aPauseToThinkDoesNotEndASentence() async {
        let (events, asked) = await play("Find a quiet place near the station", 1, 1.2, 0.75, 1.7)
        #expect(said(events) == ["Find a quiet place near the station"])
        // What was said so far is passed on at each pause, so that somebody can think about it.
        #expect(asked == ["Find a quiet place", "Find a quiet place near the station"])
        #expect(events.contains(.hearing("Find a")))
    }

    /// Taken for a sentence after all, it comes again as a whole when the person goes on within a second.
    @Test func whoeverGoesOnAtOnceHadNotFinished() async {
        let (events, _) = await play("Go to the page about queues", 1, 2.2, 0.5, 1.7)
        #expect(said(events) == ["Go to the page", "... Go to the page about queues"])
        // Meanwhile only the new words count, so that a stop among them is found.
        #expect(events.drop { $0 != .goesOn }.contains(.hearing("Go to")))
        let (later, _) = await play("Go to the page about queues", 1, 3.2, 0.5, 1.7)
        #expect(said(later) == ["Go to the page", "Go to"])
        let (aloud, _) = await play("Go to the page about queues", 1, 2.2, 0.5, 1.7, joins: false)
        #expect(said(aloud) == ["Go to the page", "Go to"])
    }

    /// Otherwise what is done already would be done a second time.
    @Test func nothingIsAddedToWhatIsDone() async {
        let (events, _) = await play("Go to the page about queues", 1, 2.2, 0.5, 1.7, isUnderway: false)
        #expect(said(events) == ["Go to the page", "Go to"] && !events.contains(.goesOn))
    }

    /// A chair, a cough or a key must not hold up what was asked for, and must not ask for it a second time.
    @Test func aNoiseAfterASentenceLeavesItAsItWas() async {
        // The noise is too short for a word: they come a quarter of a second each.
        let (events, _) = await play("Go to the page", 1, 2.2, 0.1, 1.7)
        #expect(said(events) == ["Go to the page"] && !events.contains(.goesOn))
    }

    /// A film or a fan goes on for longer than anybody wants to wait.
    @Test func aLongNoiseDoesNotHoldUpTheWork() async {
        let (events, _) = await play("Go to the page", 1, 2.2, -4, 2)
        #expect(said(events) == ["Go to the page"] && !events.contains(.goesOn))
    }

    @Test func aSentenceEndsAlthoughSomebodyTypes() async {
        // A key every half second, so that it is never silent for long.
        let keys = (0..<8).flatMap { _ in [-0.05, 0.45] }
        let (events, _) = await play("Go to the page", list: [1, 0.45] + keys)
        #expect(said(events) == ["Go to the page"])
    }

    @Test func whatIsSaidWhileTheModelsLoadIsNotLost() async {
        let listener = Listener(parts: .init(ears: FourWordsASecond(words: ["Scroll", "down"]))) { _, _, _ in true }
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        for part in [[Float]](repeating: [0.1, -0.1], count: 50) + [[Float]](repeating: [0.0005, 0.0005], count: 50) {
            feed.yield(Array(repeating: part, count: 80).flatMap(\.self))
        }
        feed.finish()
        await listener.listen(to: audio, in: 0) {
            try? await Task.sleep(for: .milliseconds(50))
            return true
        }
        var events: [ListenerEvent] = []
        for await event in listener.events {
            events.append(event)
            if case .said = event { break }
        }
        #expect(events.first == .open && said(events) == ["Scroll down"])
    }

    @Test func aNoiseIsNoSentence() async {
        let (events, asked) = await play("", 0.3, 1, 0.3, 2)
        #expect(events == [.open] && asked.isEmpty)
    }

    @Test func theNextSentenceStartsAfresh() async {
        let (events, _) = await play("Undo that again", 0.5, 0.5, 0.75, 2) { $0 == "Undo that" }
        #expect(said(events) == ["Undo that", "Undo that again"])
    }

    // MARK: Clear Dive

    @Test func asleepItTellsNobodyWhatItHears() async {
        let (events, asked) = await play("Go to the page about queues", 1, 2.2, 0.5, 40, asleep: true)
        #expect(events.isEmpty && asked.isEmpty)
    }

    /// Whoever calls it says in the same breath what they want, or takes a moment. Neither costs a word.
    @Test func thePhraseWakesIt() async {
        let (events, _) = await play("Hey Clear Dive, go to the page", 1.75, 1.7, asleep: true)
        #expect(events.first == .woken && said(events) == ["go to the page"] && !events.contains(.open))
        // The pretend recognizer begins with the first word again after a pause.
        let (paused, _) = await play("Clear Dive go to the page", 0.5, 0.9, 1, 1.7, asleep: true)
        #expect(paused.first == .woken && said(paused) == ["go to"])
        // From then on it waits half a minute, however long nobody has said a word before that.
        let (alone, _) = await play("Clear Dive", 0, 20, 0.5, 15, asleep: true)
        #expect(alone == [.woken])
        let (long, _) = await play("Clear Dive", 0, 20, 0.5, 31, asleep: true)
        #expect(long == [.woken, .quiet])
    }

    @Test func thePhraseIsNoPartOfARequest() async {
        let (events, _) = await play("Clear Dive scroll down", 1, 1.7)
        #expect(said(events) == ["scroll down"])
    }

    @Test func saysWhenNobodySpeaks() async {
        let (events, _) = await play("", 0, 31)
        #expect(events == [.open, .quiet])
    }
}
