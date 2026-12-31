import Foundation
import Testing
@testable import DiveCore

@Suite struct SpeechTurnsTests {
    static let room: Float = 0.001   // -60 dB
    static let voice: Float = 0.1    // -20 dB

    /// Feeds a steady level in buffers of 20 ms and returns every step that was not the one before it.
    private func play(_ level: Float, for seconds: Double, text: String = "", to turns: inout SpeechTurns) -> [SpeechTurns.Step] {
        var steps: [SpeechTurns.Step] = []
        for _ in 0..<Int((seconds * 50).rounded()) {
            let step = turns.hear([Float](repeating: level, count: 320), text: text)
            if step != steps.last { steps.append(step) }
        }
        return steps
    }

    @Test func waitsWhileTheRoomIsQuiet() {
        var turns = SpeechTurns()
        #expect(play(Self.room, for: 5, to: &turns) == [.waiting])
    }

    @Test func aCommandEndsAfterAShortPause() {
        var turns = SpeechTurns()
        _ = play(Self.room, for: 1, to: &turns)
        #expect(play(Self.voice, for: 0.5, text: "Scroll down", to: &turns) == [.speaking])
        #expect(play(Self.room, for: 0.28, text: "Scroll down", to: &turns) == [.speaking])
        #expect(play(Self.room, for: 0.02, text: "Scroll down", to: &turns) == [.ended(silence: 4800)])
        #expect(play(Self.room, for: 1, to: &turns) == [.waiting])
    }

    @Test func aWordTooShortToShowStillEnds() {
        var turns = SpeechTurns()
        _ = play(Self.voice, for: 0.3, to: &turns)
        #expect(play(Self.room, for: 0.3, to: &turns) == [.speaking, .ended(silence: 4800)])
    }

    @Test func aLongSentenceSurvivesACommaButNotAStop() {
        let text = "Text Sam I'm running 10 minutes late"
        var turns = SpeechTurns()
        _ = play(Self.voice, for: 0.5, text: text, to: &turns)
        #expect(play(Self.room, for: 0.5, text: text, to: &turns) == [.speaking])
        #expect(play(Self.voice, for: 0.4, text: text, to: &turns) == [.speaking])
        #expect(play(Self.room, for: 0.6, text: text + ", no", to: &turns).last == .ended(silence: 9600))
    }

    @Test func settledTextEndsASentenceInALoudRoom() {
        var turns = SpeechTurns()
        #expect(play(Self.voice, for: 1.48, text: "Volume down", to: &turns) == [.speaking])
        #expect(play(Self.voice, for: 0.04, text: "Volume down", to: &turns).first == .ended(silence: 8000))
    }

    @Test func getsUsedToASteadyNoise() {
        var turns = SpeechTurns()
        _ = play(0.01, for: 12, to: &turns)
        #expect(play(0.01, for: 1, to: &turns) == [.waiting])
        #expect(play(Self.voice, for: 0.1, to: &turns) == [.speaking])
    }

    @Test func saysOnceThatNobodySpoke() {
        var turns = SpeechTurns()
        #expect(play(Self.room, for: 70, to: &turns) == [.waiting, .quiet, .waiting])
        turns.heardWords()
        #expect(play(Self.room, for: 29, to: &turns) == [.waiting])
        #expect(play(Self.room, for: 2, to: &turns) == [.waiting, .quiet, .waiting])
    }

    @Test func noiseWithoutWordsIsStillQuiet() {
        var turns = SpeechTurns()
        var steps: [SpeechTurns.Step] = []
        for _ in 0..<31 {
            steps += play(Self.voice, for: 0.1, to: &turns) + play(Self.room, for: 0.9, to: &turns)
        }
        #expect(steps.filter { $0 == .quiet }.count == 1)
    }

    @Test func bufferSizeDoesNotMatter() {
        var turns = SpeechTurns()
        let audio = [Float](repeating: Self.voice, count: 8000) + [Float](repeating: Self.room, count: 6000)
        var heard = 0
        var end: Int?
        while heard < audio.count, end == nil {
            let buffer = audio[heard..<min(heard + 1111, audio.count)]
            heard += buffer.count
            if case .ended(let silence) = turns.hear(Array(buffer), text: "Stop") { end = heard - silence }
        }
        #expect(end == 8000)
    }
}
