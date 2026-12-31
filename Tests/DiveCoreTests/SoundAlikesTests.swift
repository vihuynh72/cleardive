@testable import DiveCore
import Testing

@MainActor struct SoundAlikesTests {
    /// The words in here that the dictionary of macOS does not know. It is a program of its own, and on a busy machine it does not always
    /// answer.
    private static let unknown: Set = [
        "Cognee", "Cogney", "Cogni", "Hine", "Ngayan", "Quynh", "Supabase", "Superbase", "Vihine", "cognee", "cogney", "cogni", "friday", "hine",
        "huynh", "kevin", "marisol", "ngayan", "paradef", "paradev", "quinn", "quynh", "supabase", "superbase", "thursday", "vexo", "vihine"
    ]
    private let names = SoundAlikes(["Cognee", "Paradev", "Clear Dive", "Granola", "Nguyen", "Vi Huynh", "Supabase", "Quynh", "Marisol", "Svelte", "Vexo", "Notion"]) {
        !unknown.contains($0)
    }

    /// All of them are what the speech models have written for a voice that said the name.
    @Test(arguments: [
        ("Put it into Cogni and ask Quinn about it.", "Put it into Cognee and ask Quynh about it."),
        ("Put it into Cogney, please.", "Put it into Cognee, please."),
        ("The Parade F site is down again.", "The Paradev site is down again."),
        ("The paradef site is down again.", "The Paradev site is down again."),
        ("Professor Ngayan moved the exam to Thursday.", "Professor Nguyen moved the exam to Thursday."),
        ("We store everything in Superbase and deploy it.", "We store everything in Supabase and deploy it."),
        ("I took the notes in granola and sent them to V. Hine.", "I took the notes in Granola and sent them to Vi Huynh."),
        ("Send them to Vihine.", "Send them to Vi Huynh."),
        ("Vexo and cogni both keep memories.", "Vexo and Cognee both keep memories."),
        ("Cogni's page is empty.", "Cognee's page is empty."),
        ("Open clear dive. Quinn has it.", "Open Clear Dive. Quynh has it."),
    ]) func findsTheName(heard: String, meant: String) { #expect(names.corrected(heard) == meant) }

    /// Some names are everyday words. Only a capital letter in the middle of a sentence means somebody.
    @Test func leavesEverydayWordsAlone() {
        let names = SoundAlikes(["Will", "An"]) { _ in true }
        for text in ["I will call you, and we will talk.", "Will you come?", "It is an old house.", "Ask Will about it."] { #expect(names.corrected(text) == text) }
    }

    /// Whoever puts a name right by hand need not say it again.
    @Test(arguments: [
        ("Put it into Cogni and ask Quinn about it.", "Put it into Cognee and ask Quynh about it.", ["Cognee", "Quynh"]),
        ("The Parade F site is down.", "Hello! The Paradev site is down. Bye.", ["Paradev"]),
        ("Send them to V. Hine.", "Send them to Vi Huynh.", ["Vi Huynh"]),
        ("Is there a way to get their car?", "Is their a way to get there car?", []),
        ("We meet at three.", "We meet at four, and Marisol comes too.", []),
        ("It rains.", "Something else is here now.", []), ("It rains.", "", []), ("", "Cognee", []),
        ("Put it into Cognee.", "Put it into Cognee", []),
    ]) func learnsFromWhatThePersonPutsRight(typed: String, now: String, names: [String]) {
        #expect(SoundAlikes([], isKnown: self.names.isKnown).learned(from: typed, to: now) == names)
    }

    @Test(arguments: [
        "We should move the meeting to Friday because the room is taken.", "I had a notion that some granola would be nice.",
        "The parade of lights was nice, and so was the view.", "Marcel said the spelt bread is better.", "We win when we go for a queen of hearts.",
        "Can you check whether the door is locked and the lights are off?", "", "Put a little more salt in, and let it cook for 10 minutes.",
        "Is it clear? Dive in when you are ready.", "Few of us had a view of the sea, and I sent the file to Kevin.",
    ]) func leavesEverythingElseAlone(text: String) { #expect(names.corrected(text) == text) }
}
