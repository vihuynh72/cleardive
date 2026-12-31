import Testing
@testable import DiveCore

/// All of it was written by the two recognizers of the app, for voices with a dozen accents.
@Suite struct WakePhraseTests {
    @Test(arguments: [
        ("Clear dive.", ""), ("Hey, clear dive.", ""), ("Clear Dive, open my mail.", "open my mail."), ("Take their dive, scroll down a bit.", "scroll down a bit."),
        ("Hey, clear die, scroll down.", "scroll down."), ("here dive open my mail", "open my mail"), ("heyclear. Hey ClearDive, stop", "stop"),
        ("so I told him no clear dive close the tab", "close the tab"), ("Clear dive. Hey, clear dive.", ""), ("Claire dives, what time is it?", "what time is it?"),
    ]) func findsWhatComesAfterIt(heard: String, rest: String) {
        #expect(WakePhrase.rest(of: heard) == rest)
    }

    @Test(arguments: ["", "Clear", "dive", "Clear the table", "It is clear that they dive here.", "Hey, claim it", "there is time", "near the dye", "a deep dive"])
    func isNotInEverything(heard: String) { #expect(WakePhrase.rest(of: heard) == nil) }

    /// Whoever is listened to already may still say it, and nothing else that begins like it is cut.
    @Test func isLeftOutOfARequest() {
        #expect(WakePhrase.without("Hey, Clear Dive, open my mail") == "open my mail" && WakePhrase.without("Clear Dive") == "")
        for text in ["Clear time machine backups", "Find a clear dive spot", "open my mail", ""] { #expect(WakePhrase.without(text) == text) }
    }

    @Test func tellsACallFromATextAboutTheApp() {
        for (text, wish) in [("Clear Dive, how late is it?", "how late is it?"), ("Clear dive scroll down a bit.", "scroll down a bit."), ("Clear Dive.", ""),
                             ("Hey Clear Dive, press enter.", "press enter."), ("Clear dive press enter.", "press enter.")] {
            #expect(WakePhrase.call(in: text) == wish, "\(text)")
        }
        for text in ["Clear Dive is a voice agent for the Mac.", "ClearDive is a voice agent.", "Clear Dive types what you say.", "Clear Dive never asks.",
                     "I built Clear Dive, and it works.", "It is clear."] { #expect(WakePhrase.call(in: text) == nil, "\(text)") }
    }
}
