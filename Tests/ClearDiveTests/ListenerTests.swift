import DiveCore
import Foundation
import Synchronization
import Testing
@testable import ClearDive

/// The listener with pretend recognizers, which understand four words for each second of voice.
@MainActor @Suite struct ListenerTests {
    private struct FourWordsASecond: Hearing {
        let words: [Substring]
        func load(from folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws {}
        func glance(_ sound: [Float]) async throws -> String {
            words.prefix(sound.count { abs($0) > 0.05 } / 4000).joined(separator: " ")
        }
        func read(_ sound: [Float]) async throws -> Heard { Heard(text: try await glance(sound), other: "") }
        func rest() async {}
    }

    /// Plays seconds of voice and silence in turns, in pieces as the microphone sends them, and returns what comes of it.
    private func play(_ words: String, _ seconds: Double..., joins: Bool = true,
                      isOver: @escaping @MainActor (String) -> Bool = { _ in false }) async -> (events: [ListenerEvent], asked: [String]) {
        var asked: [String] = []
        let listener = Listener(ears: FourWordsASecond(words: words.split(separator: " "))) { heard, _ in
            asked.append(heard.text)
            return isOver(heard.text)
        }
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        var sound = [Float](repeating: 0.0005, count: 16_000)
        for (i, part) in seconds.enumerated() {
            sound += (0..<Int(part * 16_000)).map { i % 2 == 0 ? ($0 % 2 == 0 ? 0.1 : -0.1) : 0.0005 }
        }
        for start in stride(from: 0, to: sound.count, by: 171) { feed.yield(Array(sound[start..<min(start + 171, sound.count)])) }
        feed.finish()
        await listener.listen(to: audio, in: 0, joins: joins)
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
        #expect((0.3 + 0.5 + 0.28...0.3 + 0.5 + 0.36).contains(Double(sound.count) / 16_000))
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

    @Test func aNoiseIsNoSentence() async {
        let (events, asked) = await play("", 0.3, 1, 0.3, 2)
        #expect(events == [.open] && asked.isEmpty)
    }

    @Test func theNextSentenceStartsAfresh() async {
        let (events, _) = await play("Undo that again", 0.5, 0.5, 0.75, 2) { $0 == "Undo that" }
        #expect(said(events) == ["Undo that", "Undo that again"])
    }

    @Test func saysWhenNobodySpeaks() async {
        let (events, _) = await play("", 0, 31)
        #expect(events == [.open, .quiet])
    }
}
