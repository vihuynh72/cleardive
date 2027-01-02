import Testing
@testable import DiveCore

private let apps: Set = ["safari", "messages", "notes", "app store", "calculator", "prime video", "tap forms",
                         "disney+", "visual studio code", "1password", "the unarchiver"]
private func isApp(_ name: String) -> Bool { apps.contains(name.lowercased()) }

private let spoken: [(Command?, [String])] = [
    (.stop, ["stop", "Stop.", "STOP!", "stop stop", "Stop, stop, stop.", "stop it", "stop that", "stop everything",
             "stop now", "stop for now", "stop right now", "stop right there", "right there, stop", "Stop, thank you.",
             "stop doing that", "stop moving", "stop going", "stop scrolling", "Stop scrolling down",
             "stop scrolling up", "stop the scrolling", "okay stop", "Okay, stop now.", "yeah stop", "yep stop",
             "no stop", "No, no, stop!", "um stop", "and stop", "actually stop", "alright stop", "all right stop",
             "all right, stop", "can you stop", "you can stop now", "wait", "wait wait", "Wait, wait.", "wait stop",
             "wait, no, stop", "wait a second", "hold on", "hold on a sec", "hold on there", "hold up", "hold it",
             "hang on", "whoa there", "that's enough", "okay that's enough stop"]),
    // A stop at the end wins over what came before it.
    (.stop, ["scroll down, stop", "scroll down stop", "keep scrolling down. Stop.", "open Safari stop",
             "open Safari. Stop.", "open Safari. Scroll down. Stop.", "open the third story. No, stop.",
             "Send the message. No, stop.", "send it to Sam, stop it", "Text Sam I'm late. Actually, stop."]),
    (.scroll(.down, .normal), ["scroll", "Scroll.", "scroll down", "Scroll down.", "down", "go down", "scrolled down",
                               "scrolling down", "school down", "scroll, uh, down", "yeah scroll down",
                               "can you scroll down", "um, can you scroll down please?", "scroll down right now",
                               "Could you just scroll down for me?", "scroll down for me now",
                               "scroll down scroll down", "scroll down, okay, scroll down", "and scroll down",
                               "scroll down again"]),
    (.scroll(.up, .normal), ["scroll up", "Up.", "go up", "okay now scroll up"]),
    (.scroll(.left, .normal), ["scroll left"]), (.scroll(.right, .normal), ["scroll right"]),
    (.scroll(.down, .bit), ["scroll down a bit", "scroll down a little", "down a bit", "scroll a bit down"]),
    (.scroll(.down, .page), ["down a page", "scroll one page down", "scroll down 1 page", "page down"]),
    (.scroll(.up, .page), ["scroll up a page", "scroll up one page"]),
    (.keepScrolling(.down), ["keep scrolling", "keep scrolling down", "Keep scrolled down.", "keep going down"]),
    (.keepScrolling(.up), ["keep scrolling up"]),
    (.faster, ["faster", "speed up"]), (.slower, ["slower", "slow down"]),
    (.top, ["top", "to the top", "go to the top", "Scroll to the top.", "jump to top", "Back to the top."]),
    (.bottom, ["bottom", "to the bottom", "go to the bottom"]),
    (.open("Safari"), ["open Safari", "Open Safari.", "Can you open Safari, please?", "open Safari open Safari",
                       "launch Safari", "open up Safari", "open the Safari app", "open Safari right now", "Then open Safari.",
                       "And then open Safari.", "Okay, go ahead and open Safari.", "Also, open Safari too."]),
    (.open("Messages"), ["go to Messages"]), (.open("Notes"), ["switch to Notes", "open Notes app"]),
    (.open("App Store"), ["open the App Store", "open App Store", "open the App Store app"]),
    (.open("calculator"), ["open the calculator"]), (.open("Prime Video"), ["open Prime Video"]),
    (.open("Tap Forms"), ["open Tap Forms"]), (.open("Disney+"), ["open Disney+", "Open Disney+."]),
    (.open("Visual Studio Code"), ["open Visual Studio Code"]), (.open("1Password"), ["open 1Password"]),
    (.open("The Unarchiver"), ["open The Unarchiver"]),
    (.lastApp, ["last app", "switch to the last app", "go back to the last app"]),
    (.nextTab, ["next tab", "next tap", "Next tabs.", "open next tab", "Next time."]),
    (.previousTab, ["previous tab", "go to the previous tab"]),
    (.newTab, ["new tab", "open a new tab"]), (.closeTab, ["close tab", "close the tab"]),
    (.reopenTab, ["reopen tab", "Re-open tab.", "reopen the closed tab"]),
    (.tab(3), ["tab three", "tab 3", "go to tab three"]), (.tab(9), ["switch to tab nine"]),
    (.back, ["back", "go back"]), (.forward, ["forward", "go forward"]),
    (.press("return"), ["press enter", "Press return.", "hit enter", "press the enter key", "enter"]),
    (.press("cmd+s"), ["press command S", "press Command-S.", "command S", "command+s", "Command + S."]),
    (.press("cmd+shift+t"), ["press shift command T"]), (.press("opt+2"), ["press option two"]),
    (.press("escape"), ["escape", "press escape"]), (.press("pagedown"), ["press page down"]),
    (.press("tab"), ["press tab"]), (.press("delete"), ["press delete"]),
    (.press("cmd+r"), ["refresh the page", "Reload."]), (.press("cmd+c"), ["Copy that."]), (.press("cmd+v"), ["paste it here"]),
    (.press("cmd+a"), ["select all"]), (.press("cmd+="), ["zoom in"]), (.press("cmd+-"), ["zoom out again"]),
    (.press("a"), ["press a"]), (.press("i"), ["press I"]), (.press("3"), ["press three"]),
    (.undo(times: 1), ["undo", "and do", "undo that", "undo undo"]), (.undo(times: 2), ["undo twice"]),
    (.undo(times: 3), ["undo three times", "undo 3 times", "undo three time", "And do three times"]),
    (.redo, ["redo", "re-do"]),
    (.window(.left), ["Put this window on the left half of the screen.", "move the window to the left", "left half", "Window to the left, please.",
                      "snap it to the left side of the screen"]),
    (.window(.right), ["put the window on the right side", "Right half."]), (.window(.top), ["move the window to the top half", "upper half"]),
    (.window(.bottom), ["put this window on the lower half"]), (.window(.middle), ["center the window", "put the window in the middle"]),
    (.window(.full), ["maximize", "Maximize this window.", "make it fill the screen"]), (.minimize, ["minimize", "Minimise the window."]),
    (.menu(""), ["open your settings", "Show me your menu, please.", "clear dive settings"]),
    (.menu("What you can say"), ["What can I say?", "Okay, what can you do?"]),
    (.showNumbers, ["show numbers", "Show me the numbers, please.", "numbers"]), (.hideNumbers, ["hide the numbers"]),
    (.brighter, ["brighter", "a bit brighter", "turn the brightness up", "Make the screen a bit brighter."]), (.dimmer, ["turn the brightness down a bit", "dim the screen"]),
    (.news, ["How is it going?", "okay, how's the job going", "status"]),
    (.stopWork, ["stop the job", "Can you stop working on it, please?", "Stop all jobs."]),
    (.goOnWork, ["go on with the job", "Please continue the work."]),
    (.playPause, ["play", "pause", "play or pause", "play music", "pause music", "stop music", "stop the music",
                  "Stop the video.", "stop playing", "Pause the film.", "keep playing", "go on with the movie", "pause this song"]),
    (.press("next track"), ["Next song.", "skip this song", "Play the next song, please."]), (.press("previous track"), ["previous song", "go back a track"]), (.mute, ["mute the video"]), (nil, ["play the movie", "play the song"]),
    (.volumeUp, ["volume up", "turn it up", "turn volume up", "Turn it up a bit.", "a little louder", "make it louder, please"]),
    (.volumeDown, ["volume down", "turn down the volume", "turn the volume down a little bit", "Make it a bit quieter."]),
    (.screenshot, ["Take a screenshot.", "screenshot"]), (.lock, ["Lock the screen.", "lock my Mac"]), (.sleep, ["Put the Mac to sleep, please."]),
    (.wifi(false), ["Turn the Wi-Fi off.", "turn off wifi"]), (.wifi(true), ["Turn on the Wi-Fi", "switch wifi on"]),
    (.dark(true), ["Turn on dark mode.", "dark mode", "switch to dark mode"]), (.dark(false), ["turn dark mode off", "Light mode, please."]),
    (.keepScrolling(.down, isSlow: true), ["Keep scrolling slowly so I can see each idea.", "scroll down slowly", "Can you keep scrolling down slowly so that I can read it?"]),
    (.stayOn, ["Keep listening.", "Please don't stop listening", "always listen", "Stay on"]),
    (.focus(""), ["Focus.", "focus mode on", "Turn on focus mode, please.", "turn focus on"]), (.focus("my essay"), ["focus on my essay", "Okay, can you focus on my essay, please?"]),
    (.focus("the CS 146 homework"), ["Focus on the CS 146 homework."]), (.stopFocus, ["Stop focusing.", "focus off", "turn off focus mode"]),
    (nil, ["Focus on the search field", "focus on my search bar", "focus on the second result", "Focus on the window on the left.", "focus on the text box", "focus on the next tab", "focus on",
           "focus on Safari", "focus on my messages", "focus on the calculator", "focus on my essay and open Word", "Focus on my essay. Then open Word.", "focus on my", "what should I focus on",
           "the camera does not focus", "tell Sam to focus on my essay", "focus on that", "stop focusing on the sidebar"]),
    (.rest, ["That's all, thank you.", "Okay, that's all for now.", "Stop listening.", "Go to sleep", "Bye."]),
    (.volume(30), ["volume thirty", "volume 30", "Volume 30%.", "set the volume to thirty percent"]),
    (.volume(0), ["volume zero"]), (.volume(45), ["volume forty-five"]),
    (.volume(100), ["volume one hundred", "volume a hundred"]),
    (.mute, ["mute", "meet", "Mute."]), (.unmute, ["unmute", "un-mute"]),
    // Half a command, or no command at all.
    (nil, ["", "um", "please", "okay", "hello", "school", "tab", "volume", "volume a", "set the volume", "press",
           "press page", "press command", "command", "right", "left", "hold", "no", "can", "could", "and", "s", "three",
           "open", "open it", "go to", "go to the", "undo three", "and do three"]),
    // Ordinary speech that starts or ends like a command.
    (nil, ["tell Sam to scroll down", "I said stop", "don't stop", "stop recording",
           "Text Sam, I can't wait.", "send the message no stop by the store", "find the next bus stop", "Milk, eggs, enough.",
           "stop the server", "stop working on the website", "how is it going with Sam", "stop by the store", "stop and open Safari", "wait for me", "wait for the page to load",
           "scroll sideways", "scroll down the list", "scroll down and click it", "the top story",
           "can you scroll down to the pricing section", "back to the drawing board", "close the tab on the right",
           "forward this to Sam", "play some jazz", "meet me at five", "and do the dishes", "and do that",
           "copy the link", "paste it into the search field", "select all the photos", "reload the server",
           "enter my password", "press a button", "press I agree", "press delete account", "press the big red button",
           "press s and t", "Option two", "Option B.", "option one"]),
    // Not the name of an app on this Mac.
    (nil, ["open source software is great", "launch was a success", "open question about pricing", "open when you can",
           "go to Sam's house tomorrow", "go to line five", "go to back",
           "open Google", "open Amazon Prime Video", "open the third story", "open two results in new tabs",
           "open that link", "open a new window", "go to the next page", "open the settings", "go to youtube.com",
           "open my email and reply to the last one"]),
    (nil, ["add a dark mode to my site", "is the wifi on", "that's all I know about it", "put the baby to sleep", "lock the front door", "say goodbye to Sam", "make it a bit bigger"]),
    (nil, ["volume -5", "volume .5", "volume 0.5", "volume +5", "volume + 5", "volume 101", "volume loud",
           "volume thirty one hundred", "tab zero", "switch to tab ten", "undo zero times"]),
]

@Suite struct CommandMatcherTests {
    @Test func understandsWhatIsSaidAndNothingElse() {
        for (command, phrases) in spoken {
            for phrase in phrases {
                #expect(CommandMatcher.match(phrase, isApp: isApp) == command, "\"\(phrase)\"")
                if command == .stop { #expect(CommandMatcher.isSafeEarly(phrase, isApp: isApp), "\"\(phrase)\"") }
            }
        }
    }

    @Test(arguments: ["next tab", "previous tab", "scroll down a bit", "scroll up a page", "keep scrolling down",
                      "volume thirty five", "volume 35", "volume 100"])
    func actsEarlyOnAClosedPhrase(_ partial: String) {
        #expect(CommandMatcher.isSafeEarly(partial, isApp: isApp))
    }

    @Test(arguments: ["scroll", "scroll down", "keep scrolling", "down", "faster", "top", "undo", "undo three",
                      "and do", "and do three", "press a", "press I", "press delete", "command S", "enter", "back",
                      "forward", "play", "mute", "meet", "close tab", "close the tab", "open Safari", "tab three",
                      "go back", "press command T", "next time",
                      "volume a", "volume 3", "volume thirty", "turn the volume up", "stop the music"])
    func waitsWhenMoreMayFollow(_ partial: String) {
        #expect(!CommandMatcher.isSafeEarly(partial, isApp: isApp))
    }

    @Test(arguments: ["open Safari. Scroll down.", "go to Messages, press enter", "open Dr. X"])
    func twoSentencesAreNeverAName(_ text: String) {
        #expect(CommandMatcher.match(text) { _ in true } == nil)
    }

    @Test(arguments: [
        ("Opus 5.6", ["Switch back to Opus.", "Okay, change the model to Opus, please.", "Let's use Opus 5.6.", "Use Opus 56", "Use Op. 56",
                      "Switch model to Opus", "Set the model to Opus", "go back to Opus", "Can you use the Opus model instead?"]),
        ("GPT-6 Luna", ["Switch to GPT", "use Open AI", "Switch to GPT-6 Lunar."]), ("Sonnet 5.5", ["Switch to the 5.51."]),
        (nil, ["switch to Notes", "use the first one", "go to the plan", "go back to 55", "use Opus to write a poem", "Opus"]),
    ] as [(String?, [String])])
    func switchesTheModelAfterTheApps(model: String?, spoken: [String]) {
        let engines = Engine.claude(.claudePlan) + Engine.openAI
        for said in spoken {
            let command = CommandMatcher.match(said, isApp: isApp) { Engine.named($0, in: engines) != nil }
            let name = if case .model(let name) = command { Engine.named(name, in: engines)?.name } else { String?.none }
            #expect(name == model, "\"\(said)\"")
        }
    }

    @Test func knowsWhatIsAskedFor() {
        for nothing in ["Okay.", "So.", "Mm-hmm.", "Thank you.", "Okay, thanks.", "And then", "Um, yeah, okay.", ""] {
            #expect(CommandMatcher.request(in: nothing) == "", "\(nothing)")
        }
        #expect(CommandMatcher.request(in: "Okay, so open the comments, please.") == "open the comments")
        #expect(CommandMatcher.request(in: "No.") == "No")
        let long = Array(repeating: "word", count: 200).joined(separator: " ")
        #expect(CommandMatcher.request(in: long) == long)
    }

    @Test func ignoresMoreThanThirtyWords() {
        let stops = Array(repeating: "stop", count: 31)
        #expect(CommandMatcher.match(stops.dropLast().joined(separator: " "), isApp: isApp) == .stop)
        #expect(CommandMatcher.match(stops.joined(separator: " "), isApp: isApp) == nil)
    }

    @Test func takesWellUnderAMillisecond() {
        let phrases = spoken.flatMap(\.1) + [Array(repeating: "so", count: 5_000).joined(separator: " ")]
        let took = ContinuousClock().measure {
            for phrase in phrases {
                _ = CommandMatcher.match(phrase, isApp: isApp)
                _ = CommandMatcher.isSafeEarly(phrase, isApp: isApp)
            }
        }
        // A millisecond for each pair of calls leaves room for a slow machine and a debug build.
        #expect(took < .milliseconds(phrases.count))
    }
}

@Suite struct AgreedCommandTests {
    @Test func theSecondRecognizerHelpsWhereTheFirstUnderstoodNothing() {
        #expect(Command.agreed(nil, .faster) == .faster)
        #expect(Command.agreed(.faster, nil) == .faster)
        #expect(Command.agreed(.faster, .slower) == .faster)
        #expect(Command.agreed(nil, nil) == nil)
    }

    @Test func bothHaveToHearTheSameLetter() {
        #expect(Command.agreed(.press("cmd+shift+e"), .press("cmd+shift+t")) == nil)
        #expect(Command.agreed(.press("cmd+q"), nil) == nil)
        #expect(Command.agreed(.press("cmd+s"), .press("cmd+s")) == .press("cmd+s"))
        // Digits and named keys do not sound alike.
        #expect(Command.agreed(.press("cmd+3"), nil) == .press("cmd+3"))
        #expect(Command.agreed(.press("return"), nil) == .press("return"))
    }

    @Test func knowsAQuestion() {
        for text in ["How long does it take to Santa Cruz", "Okay, what's the newest comment about?", "Is it raining", "Tell me who wrote it", "The price of the second one?"] {
            #expect(CommandMatcher.isQuestion(text), "\(text)")
        }
        for text in ["Open the comments", "Can you open the comments", "Whatever, close it", "", "Island hopping deals"] { #expect(!CommandMatcher.isQuestion(text), "\(text)") }
    }
}
