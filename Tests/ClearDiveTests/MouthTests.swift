import Testing
@testable import ClearDive

@MainActor @Suite struct MouthTests {
    /// Names and numbers alone could be anything, and the own voice says them best.
    @Test(arguments: ["The comments are open.", "Clair de Lune, by Debussy", "Sam Lee or Mai Nguyen?", "Three", "Lisbon: 62 °F", ""])
    func englishHasItsOwnVoice(text: String) { #expect(LentVoice.voice(for: text) == nil) }

    @Test(arguments: [("Bài tập này về cách cây biến ánh sáng thành đường.", "vi"), ("Je serai en retard d'une heure.", "fr")])
    func anotherLanguageGetsAVoiceThatKnowsIt(text: String, language: String) async throws {
        // A Mac can have been set up without it.
        guard let voice = LentVoice.voice(for: text) else { return }
        #expect(voice.language.hasPrefix(language))
        let sound = try #require(await LentVoice().sound(of: text, voice))
        #expect(sound.rate > 8000 && Double(sound.samples.count) / sound.rate > 1 && sound.samples.contains { abs($0) > 0.05 })
    }
}
