import Foundation
import Testing
@testable import DiveCore

@Suite struct SpeechTurnsTests {
    static let room: Float = 0.001   // -60 dB
    static let voice: Float = 0.1    // -20 dB

    /// Feeds a steady level in buffers of 20 ms and returns every step that was not the one before it.
    private func play(_ level: Float, for seconds: Double, to turns: inout SpeechTurns) -> [SpeechTurns.Step] {
        var steps: [SpeechTurns.Step] = []
        for _ in 0..<Int((seconds * 50).rounded()) {
            let step = turns.hear([Float](repeating: level, count: 320))
            if step != steps.last { steps.append(step) }
        }
        return steps
    }

    @Test func waitsWhileTheRoomIsQuiet() {
        var turns = SpeechTurns()
        #expect(play(Self.room, for: 5, to: &turns) == [.waiting])
    }

    @Test func countsTheSilenceUntilTheSentenceEnds() {
        var turns = SpeechTurns()
        _ = play(Self.room, for: 1, to: &turns)
        // The first moment could still be a click.
        #expect(play(Self.voice, for: 0.5, to: &turns) == [.waiting, .speaking])
        #expect(turns.silence == 0)
        #expect(play(Self.room, for: 0.3, to: &turns) == [.speaking])
        #expect(turns.silence == 0.3)
        #expect(turns.end() == 4800)
        #expect(play(Self.room, for: 1, to: &turns) == [.waiting])
        #expect(play(Self.voice, for: 0.1, to: &turns) == [.waiting, .speaking])
    }

    @Test func countsTheTimeWithoutANewWord() {
        var turns = SpeechTurns()
        _ = play(Self.voice, for: 1, to: &turns)
        #expect(turns.sameWords == 0)
        turns.read("Volume")
        _ = play(Self.voice, for: 0.4, to: &turns)
        turns.read("Volume down")
        _ = play(Self.voice, for: 1, to: &turns)
        turns.read("Volume down")
        #expect(turns.sameWords == 1)
        // In a loud room the last half second is surely free of the sentence.
        #expect(turns.end() == 8000)
    }

    @Test func aVoiceThatComesBackBringsANewWord() {
        var turns = SpeechTurns()
        _ = play(Self.voice, for: 0.5, to: &turns)
        turns.read("Text Sam")
        _ = play(Self.room, for: 1.4, to: &turns)
        #expect(turns.sameWords == 1.4)
        _ = play(Self.voice, for: 0.1, to: &turns)
        #expect(turns.sameWords <= 0.1)
    }

    @Test func aKeyIsNoVoice() {
        var turns = SpeechTurns()
        for _ in 0..<4 { #expect(play(Self.voice, for: 0.06, to: &turns) + play(Self.room, for: 0.2, to: &turns) == [.waiting, .waiting]) }
        _ = play(Self.voice, for: 0.5, to: &turns)
        for _ in 0..<4 { _ = play(Self.room, for: 0.44, to: &turns) + play(Self.voice, for: 0.06, to: &turns) }
        #expect(turns.silence == 2)
    }

    @Test func aLoudNoiseIsNoNewWord() {
        var turns = SpeechTurns()
        _ = play(Self.voice, for: 0.5, to: &turns)
        turns.read("Text Sam")
        for _ in 0..<4 { _ = play(Self.room, for: 0.4, to: &turns) + play(Self.voice, for: 0.1, to: &turns) }
        #expect(turns.silence == 0 && turns.sameWords < 0.1)
        #expect(turns.sinceWord == 2)
    }

    @Test func getsUsedToASteadyNoise() {
        var turns = SpeechTurns()
        _ = play(0.01, for: 12, to: &turns)
        _ = turns.end()
        #expect(play(0.01, for: 1, to: &turns) == [.waiting])
        #expect(play(Self.voice, for: 0.1, to: &turns) == [.waiting, .speaking])
    }

    /// Whoever could not close the microphone at the first time gets another chance.
    @Test func saysEveryHalfMinuteThatNobodySpoke() {
        var turns = SpeechTurns()
        #expect(play(Self.room, for: 70, to: &turns) == [.waiting, .quiet, .waiting, .quiet, .waiting])
        turns.read("Hello")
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
        while heard < audio.count, turns.silence < 0.3 {
            let buffer = audio[heard..<min(heard + 1111, audio.count)]
            heard += buffer.count
            _ = turns.hear(Array(buffer))
        }
        #expect(heard - turns.end() == 8000)
    }
}
