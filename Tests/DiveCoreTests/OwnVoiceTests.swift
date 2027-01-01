import Foundation
import Testing
@testable import DiveCore

@Suite struct OwnVoiceTests {
    /// Syllables of a voice with this pitch, four in a second.
    private func voice(_ pitch: Float, seconds: Double, loudness: Float = 0.2) -> [Float] {
        (0..<Int(seconds * 16_000)).map { i in
            let time = Float(i) / 16_000, syllable = max(0, sinf(2 * .pi * 2 * time)), tune = 1 + 0.05 * sinf(2 * .pi * 0.7 * time)
            return loudness * syllable * (1...8).reduce(Float(0)) { $0 + sinf(2 * .pi * pitch * tune * Float($1) * time) / Float($1) }
        }
    }

    /// The loudspeaker distorts a little, and two walls send it back.
    private func room(_ sound: [Float], late: Int) -> [Float] {
        let played = sound.map { tanhf(2 * $0) / 2 }
        func at(_ i: Int) -> Float { played.indices.contains(i) ? played[i] : 0 }
        return sound.indices.map { 0.6 * at($0 - late) - 0.3 * at($0 - late - 90) + 0.15 * at($0 - late - 410) }
    }

    private func loudness(_ sound: ArraySlice<Float>) -> Float { (sound.reduce(0) { $0 + $1 * $1 } / Float(sound.count)).squareRoot() }

    @Test(arguments: [200, 1600, 3900]) func isTakenOut(late: Int) {
        let own = voice(190, seconds: 8), all = room(own, late: late), start = 60_000, heard = Array(all[start..<start + 38_400])
        #expect(loudness(OwnVoice.removed(from: heard, own: own, at: start)[...]) < loudness(heard[...]) * 0.1)
        // The microphone hands its sound over in pieces, so nobody knows the place exactly.
        #expect(loudness(OwnVoice.removed(from: heard, own: own, at: start + 1200)[...]) < loudness(heard[...]) * 0.1)
        // Somebody speaks for half a second, not as loud as the app.
        let person = voice(310, seconds: 0.5, loudness: 0.06), place = 20_000
        var both = heard
        for (i, sample) in person.enumerated() { both[place + i] += sample }
        let rest = OwnVoice.removed(from: both, own: own, at: start), part = rest[place..<place + person.count]
        let alike = zip(part, person).reduce(Float(0)) { $0 + $1.0 * $1.1 } / (loudness(part) * loudness(person[...]) * Float(person.count))
        #expect(alike > 0.8 && loudness(rest[..<place]) < loudness(part) * 0.3)
    }

    @Test func leavesEverythingElseAlone() {
        let person = voice(310, seconds: 2)
        #expect(OwnVoice.removed(from: person, own: [], at: 0) == person && OwnVoice.removed(from: [0.1, 0.2], own: person, at: 0) == [0.1, 0.2])
        // Nothing was heard of it, because it goes to a headset.
        let rest = OwnVoice.removed(from: [Float](repeating: 0, count: 6400), own: person, at: 0)
        #expect(rest.allSatisfy { $0 == 0 })
    }

    @Test func aStopInTheTextIsNone() {
        for (words, text, isStop) in [("Stop!", "It takes an hour", true), ("to drive to stop Santa Cruz", "It takes an hour to drive to Santa Cruz", true), ("It takes an hour", "It takes an hour", false),
                                      ("the next stop is", "The next stop is Diridon", false), ("the next stop stop", "The next stop is Diridon", true), ("nonstop", "It is a flight", false)] {
            #expect(OwnVoice.isStop(words, during: text) == isStop, "\(words)")
        }
    }
}
