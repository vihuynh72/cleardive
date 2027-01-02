import Foundation

/// Turns what the speech recogniser wrote into a command. Only a whole sentence can match,
/// and anything in doubt is nothing.
public enum CommandMatcher {
    /// `isApp` says whether a name, as it was heard, is an app on this Mac, and `isModel` whether it is an AI model.
    public static func match(_ text: String, isApp: (String) -> Bool, isModel: (String) -> Bool = { _ in false }) -> Command? {
        let said = words(in: text)
        return read(said, isApp: isApp)?.command ?? model(said, isModel: isModel)
    }

    /// Whether the text is already a command that can run before the sentence is over.
    /// In doubt it is false, because a short wait costs less than a wrong action.
    public static func isSafeEarly(_ text: String, isApp: (String) -> Bool) -> Bool {
        read(words(in: text), isApp: isApp)?.isClosed == true
    }

    /// What somebody asks for, without the small words around it, as in "Okay, open the comments, please". Empty when
    /// there is nothing else.
    public static func request(in text: String) -> String {
        heard(trimmed(words(in: text, most: .max), start: fillers, end: fillers)) ?? ""
    }

    /// Whether somebody wants to know something, and not only that something is done.
    public static func isQuestion(_ text: String) -> Bool {
        let asked = request(in: text).lowercased()
        return text.contains("?") && !asked.isEmpty || questions.contains { asked == $0 || asked.hasPrefix($0 + " ") }
    }

    private static let questions = ["what", "whats", "what's", "how", "hows", "how's", "when", "where", "who", "whos", "who's", "which", "whose",
                                    "why", "is", "are", "was", "were", "does", "do i", "do we", "did", "has", "have", "tell me"]

    /// What somebody picks while the numbers are shown, as in "seven", "click number 12" or "double click three".
    public static func pick(in text: String) -> Command? {
        // "Too" is a two here.
        var said = trimmed(trimmed(words(in: text), start: openers), end: closers.subtracting(["too"]))
        let ways: [(String, MouseButton, Int)] = [("double click", .left, 2), ("right click", .right, 1), ("click", .left, 1), ("press", .left, 1), ("tab", .left, 1),
                                                  ("open", .left, 1), ("pick", .left, 1), ("take", .left, 1), ("select", .left, 1), ("choose", .left, 1)]
        let way = ways.first { phrase(said.prefix($0.0.split(separator: " ").count)) == $0.0 }
        if let way { said = said.dropFirst(way.0.split(separator: " ").count) }
        said = trimmed(said, start: ["on", "the", "number", "numbers"])
        guard let number = number(said.map(\.plain)), number > 0 else { return nil }
        return .pick(number, button: way?.1 ?? .left, count: way?.2 ?? 1)
    }

    /// Up to 999, as in "42", "forty two", "one hundred and twelve" and "one twelve".
    private static func number(_ said: [String]) -> Int? {
        let name = said.joined(separator: " ")
        if let number = numbers[name] ?? alikes[name] ?? Int(name) { return (0...999).contains(number) ? number : nil }
        guard let first = said.first.flatMap({ numbers[$0] }), (1...9).contains(first) else { return nil }
        let rest = said.dropFirst().filter { !["hundred", "and"].contains($0) }.joined(separator: " ")
        // "Seven eight" is no number.
        guard let more = rest.isEmpty ? 0 : numbers[rest], said.contains("hundred") ? more < 100 : (10..<100).contains(more) else { return nil }
        return first * 100 + more
    }

    /// Where only a number makes sense, these are numbers too.
    private static let alikes = ["won": 1, "to": 2, "too": 2, "tree": 3, "free": 3, "for": 4, "sex": 6, "ate": 8, "nein": 9, "tan": 10]

    private struct Reading {
        let command: Command
        /// Nothing that people usually say next would turn it into something else.
        let isClosed: Bool
    }

    private static func read(_ said: Words, isApp: (String) -> Bool) -> Reading? {
        let words = trimmed(said, start: openers)
        // A stop counts on its own, after another stop and after any other command. After a request it needs a pause that
        // can be heard, as in "send it. No, stop", because "tell Sam to stop" is none.
        if let (before, stop) = beforeStop(words), before.isEmpty || read(before, isApp: isApp) != nil
            || before.last!.endsSentence && stop.contains("stop") {
            return Reading(command: .stop, isClosed: true)
        }
        let asked = onlyOnce(trimmed(words, end: closers))
        // "Keep scrolling slowly, so that I can read it" says what for. In other requests that can be something to do as well.
        if let why = asked.indices.first(where: { asked[$0...].starts(with: ["so", "i", "can"]) { $0.plain == $1 } || asked[$0...].starts(with: ["so", "that", "i", "can"]) { $0.plain == $1 } }),
           let reading = read(asked[..<why], isApp: isApp) {
            switch reading.command { case .keepScrolling, .slower, .faster: return reading; default: break }
        }
        return phrases[phrase(asked)] ?? chord(asked) ?? app(asked, isApp: isApp) ?? focus(asked, isApp: isApp)
            // Only now, because "undo" is often heard as "and do".
            ?? (words.first?.plain == "and" ? read(words.dropFirst(), isApp: isApp) : nil)
    }

    // MARK: - Tidying

    private struct Word {
        /// The word inside the original text.
        let heard: Substring
        /// The word as the tables spell it.
        let plain: String
        /// Whether a full stop, a comma or the like comes right after it.
        var endsSentence: Bool { heard.base[heard.endIndex...].first.map { ".,?!".contains($0) } ?? false }
    }
    private typealias Words = ArraySlice<Word>

    private static let spellings = ["scrolled": "scroll", "scrolling": "scroll", "scrolls": "scroll",
                                    "tabs": "tab", "tap": "tab"]
    private static let noises: Set = ["um", "uh", "erm", "hmm", "mm", "mhm", "huh", "please", "okay", "ok"]
    private static let openers: Set = ["now", "just", "hey", "so", "no", "oh", "yes", "yeah", "yep", "actually", "then", "also",
                                       "well", "alright", "all right", "go ahead", "can you", "could you", "would you", "will you"]
    private static let closers: Set = ["now", "right now", "for now", "for me", "again", "too", "thanks", "thank you"]
    /// What asks for nothing by itself. A "no" does, because it can mean that something is going wrong.
    private static let fillers = openers.union(closers).union(["and"]).subtracting(["no"])
    /// What may stand around a stop. "for me" may not, because "wait for me" is not a stop.
    private static let stopFillers = openers.union(closers).subtracting(["for me"])
        .union(["and", "here", "there", "right here", "right there"])

    /// None for a text that is too long. No command has more than 30 words, and a long dictation must not take time.
    private static func words(in text: String, most: Int = 30) -> Words {
        let pieces = text.split(maxSplits: most, whereSeparator: \.isWhitespace)
        return pieces.count > most ? [] : pieces.flatMap(words(of:))[...]
    }

    private static func words(of piece: Substring) -> [Word] {
        var heard = piece
        // The sign of "-5" and the point of ".5" stay, so that neither is taken for 5.
        while heard.first?.isPunctuation == true, heard.dropFirst().first?.isNumber != true { heard.removeFirst() }
        while heard.last?.isPunctuation == true { heard.removeLast() }
        var parts = heard.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == "+" }
        // "Command-S" is two words, but the plus in "Disney+" is part of the name.
        if parts.contains(where: \.isEmpty) { parts = [heard] }
        return parts.compactMap { part in
            let plain = part.lowercased().filter { $0 != "'" && $0 != "’" }
            return plain.isEmpty || noises.contains(plain) ? nil : Word(heard: part, plain: spellings[plain] ?? plain)
        }
    }

    private static func phrase(_ words: Words) -> String {
        words.map(\.plain).joined(separator: " ")
    }

    /// Takes fillers of one or two words off the start and the end, however many there are.
    private static func trimmed(_ words: Words, start: Set<String> = [], end: Set<String> = []) -> Words {
        var rest = words
        while let n = [2, 1].first(where: { start.contains(phrase(rest.prefix($0))) }) { rest = rest.dropFirst(n) }
        while let n = [2, 1].first(where: { end.contains(phrase(rest.suffix($0))) }) { rest = rest.dropLast(n) }
        return rest
    }

    /// "scroll down scroll down" is one command said twice.
    private static func onlyOnce(_ words: Words) -> Words {
        let plain = words.map(\.plain)
        let n = plain.indices.dropFirst().first { plain.count % $0 == 0 && plain.dropFirst($0) == plain.dropLast($0) }
        return words.prefix(n ?? words.count)
    }

    // MARK: - Stop

    /// None is longer than four words.
    private static let stops: Set = [
        "stop", "stop it", "stop that", "stop this", "stop everything", "stop moving", "stop going", "stop doing that",
        "stop scroll", "stop scroll up", "stop scroll down", "stop the scroll", "stop that scroll", "stop typing",
        "stop clicking", "stop for me", "you can stop", "halt", "whoa", "woah", "enough", "thats enough",
        "wait", "wait a second", "wait a sec", "wait a minute", "hold on", "hold on a second", "hold on a sec",
        "hold up", "hold it", "hang on", "hang on a second", "hang on a sec",
    ]

    /// The stop at the end and what was said before it, or nil when the text does not end in a stop.
    private static func beforeStop(_ words: Words) -> (before: Words, stop: String)? {
        let said = trimmed(words, end: stopFillers)
        guard let n = [4, 3, 2, 1].first(where: { stops.contains(phrase(said.suffix($0))) }) else { return nil }
        return (trimmed(said.dropLast(n), end: stopFillers), phrase(said.suffix(n)))
    }

    // MARK: - Phrases

    private static let phrases: [String: Reading] = {
        var table: [String: Reading] = [:]
        func add(_ command: Command, closed: Bool = false, _ spoken: String) {
            for phrase in spoken.components(separatedBy: "|") {
                table[phrase] = Reading(command: command, isClosed: closed)
            }
        }
        let sizes: [String: Command.Distance] = [
            "a bit": .bit, "a little": .bit, "a little bit": .bit, "a bit more": .bit, "a little more": .bit,
            "a page": .page, "one page": .page, "1 page": .page,
        ]
        for way in Command.Direction.allCases {
            let d = way.rawValue
            // "scroll down" is sometimes heard as "school down", but "school" alone is only a word.
            add(.scroll(way, .normal), "scroll \(d)|scroll \(d) more|school \(d)")
            for (size, distance) in sizes {
                add(.scroll(way, distance), closed: true, "scroll \(d) \(size)|scroll \(size) \(d)|school \(d) \(size)")
                add(.scroll(way, distance), "\(d) \(size)|go \(d) \(size)")
            }
            add(.press(d), "\(d) arrow")
        }
        for way in [Command.Direction.up, .down] {
            let d = way.rawValue
            add(.scroll(way, .normal), "\(d)|go \(d)")
            add(.scroll(way, .page), "page \(d)")
            add(.keepScrolling(way), closed: true,
                "keep scroll \(d)|keep on scroll \(d)|start scroll \(d)|keep going \(d)")
        }
        // Without a direction it is down, but only a finished sentence shows that no "up" follows.
        add(.scroll(.down, .normal), "scroll")
        add(.keepScrolling(.down), "keep scroll|keep on scroll|start scroll")
        for (lead, way) in [("", Command.Direction.down), (" down", .down), (" up", .up)] {
            add(.keepScrolling(way, isSlow: true), "keep scroll\(lead) slowly|scroll\(lead) slowly|slowly scroll\(lead)|keep slowly scroll\(lead)")
        }
        add(.faster, "faster|go faster|scroll faster|a bit faster|speed up")
        add(.slower, "slower|go slower|scroll slower|a bit slower|slow down|slowly")
        for lead in ["", "to ", "to the ", "go to ", "go to the ", "scroll to ", "scroll to the ", "jump to ",
                     "jump to the ", "take me to the ", "back to the ", "go back to the "] {
            add(.top, "\(lead)top")
            add(.bottom, "\(lead)bottom")
        }

        for lead in ["", "go to ", "go to the ", "switch to ", "switch to the ", "open ", "open the "] {
            add(.nextTab, closed: true, "\(lead)next tab")
            add(.previousTab, closed: true, "\(lead)previous tab")
            add(.lastApp, "\(lead)last app|\(lead)previous app")
        }
        add(.lastApp, "go back to the last app")
        add(.newTab, "new tab|open new tab|open a new tab")
        add(.closeTab, "close tab|close the tab|close this tab")
        add(.reopenTab, "reopen tab|re open tab|reopen the tab|reopen closed tab|reopen the closed tab")
        add(.reopenTab, "reopen the last tab|reopen last closed tab|open the closed tab|restore tab")
        // Some voices' "tab" is heard as "time".
        add(.nextTab, "next time")
        add(.previousTab, "previous time")
        add(.newTab, "new time")
        add(.closeTab, "close time")
        add(.tab(2), "go to tattoo")
        add(.back, "back|go back")
        add(.forward, "forward|go forward")

        // "undo" is often heard as "and do".
        add(.undo(times: 1), "undo|and do|undo that|undo it|undo once")
        add(.undo(times: 2), "undo twice")
        add(.redo, "redo|re do|redo that|redo it")
        add(.press("return"), "enter|return")
        add(.press("escape"), "escape")
        add(.press("cmd+r"), "refresh|reload|refresh the page|reload the page|refresh this page|reload this page")
        add(.press("cmd+c"), "copy|copy it|copy that|copy this")
        add(.press("cmd+v"), "paste|paste it|paste that|paste it here")
        add(.press("cmd+a"), "select all|select everything")
        add(.press("cmd+="), "zoom in")
        add(.press("cmd+-"), "zoom out")

        add(.playPause, "play|pause|play pause|play or pause|resume|play it|pause it|stop playing")
        add(.playPause, "unpause|keep playing|go on playing|continue playing")
        // "Play the movie" can mean one that is in view and has not begun.
        for thing in ["video", "the video", "music", "the music"] { add(.playPause, "play \(thing)") }
        for thing in ["video", "the video", "music", "the music", "film", "the film", "movie", "the movie"] {
            add(.playPause, "pause \(thing)|resume \(thing)|stop \(thing)|continue \(thing)|unpause \(thing)|go on with \(thing)")
            add(.mute, "mute \(thing)")
            add(.unmute, "unmute \(thing)")
        }
        for thing in ["song", "the song", "this song", "episode", "the episode", "the show", "the podcast"] {
            // "Play the song" mostly means one that is in view.
            add(.playPause, "pause \(thing)|resume \(thing)|stop \(thing)|continue \(thing)")
        }
        for thing in ["song", "track"] {
            add(.press("next track"), "next \(thing)|skip \(thing)|skip this \(thing)|skip the \(thing)|play the next \(thing)|play next \(thing)")
            add(.press("previous track"), "previous \(thing)|play the previous \(thing)|go back a \(thing)|go back one \(thing)")
        }
        for size in ["", " more"] + sizes.keys.filter({ !$0.hasSuffix("page") }).map({ " \($0)" }) {
            add(.volumeUp, "volume up\(size)|turn volume up\(size)|turn the volume up\(size)|turn up the volume\(size)|turn it up\(size)|raise the volume\(size)")
            add(.volumeDown, "volume down\(size)|turn volume down\(size)|turn the volume down\(size)|turn down the volume\(size)|turn it down\(size)|lower the volume\(size)")
        }
        for lead in ["", "make it "] {
            for size in ["", "a bit ", "a little ", "a little bit ", "much ", "even "] {
                add(.volumeUp, "\(lead)\(size)louder")
                add(.volumeDown, "\(lead)\(size)quieter|\(lead)\(size)softer")
            }
        }
        add(.mute, "mute|meet|mute it|mute the sound|mute the volume|mute the audio")
        add(.unmute, "unmute|un mute|unmute it|unmute the sound|unmute the volume|unmute the audio")

        let sides: [Command.Place: [String]] = [.left: ["left"], .right: ["right"], .top: ["top", "upper"], .bottom: ["bottom", "lower"]]
        for (place, names) in sides {
            for name in names {
                let half = "\(name) half|\(name) half of the screen", side = "\(half)|\(name)|\(name) side|\(name) side of the screen"
                add(.window(place), half)
                for to in ["to the", "on the"] {
                    for end in side.components(separatedBy: "|") {
                        for lead in ["", "put ", "move ", "snap "] {
                            for what in ["window", "the window", "this window"] { add(.window(place), "\(lead)\(what) \(to) \(end)") }
                            // "Move it to the left" can mean anything that is on the screen.
                            if !lead.isEmpty, end.hasSuffix("screen") { add(.window(place), "\(lead)it \(to) \(end)|\(lead)this \(to) \(end)") }
                        }
                    }
                }
            }
        }
        add(.screenshot, "screenshot|take screenshot|take a screenshot|take a screenshot of this|take a screenshot of the screen|take a screenshot of my screen")
        for mac in ["screen", "the screen", "my screen", "mac", "the mac", "my mac", "this mac", "the computer", "my computer"] {
            add(.lock, "lock \(mac)")
            if !mac.hasSuffix("screen") { add(.sleep, "put \(mac) to sleep") }
        }
        for (isOn, way) in [(true, "on"), (false, "off")] {
            for wifi in ["wifi", "wi fi"] {
                add(.wifi(isOn), "\(wifi) \(way)")
                for turn in ["turn", "switch"] { add(.wifi(isOn), "\(turn) \(way) \(wifi)|\(turn) \(way) the \(wifi)|\(turn) \(wifi) \(way)|\(turn) the \(wifi) \(way)") }
            }
            for turn in ["turn", "switch"] {
                add(.dark(isOn), "\(turn) \(way) dark mode|\(turn) dark mode \(way)")
                add(.dark(!isOn), "\(turn) \(way) light mode|\(turn) light mode \(way)")
            }
            for focus in ["focus", "focus mode"] {
                // "Focus on" alone is the beginning of something longer.
                if focus != "focus" || !isOn { add(isOn ? .focus("") : .stopFocus, "\(focus) \(way)") }
                for turn in ["turn", "switch"] { add(isOn ? .focus("") : .stopFocus, "\(turn) \(way) \(focus)|\(turn) \(focus) \(way)") }
            }
        }
        for lead in ["", "use ", "go to ", "switch to "] {
            add(.dark(true), "\(lead)dark mode")
            add(.dark(false), "\(lead)light mode")
        }
        add(.rest, "stop listening|you can stop listening|thats all|that is all|that was all|thats all for today|go to sleep|goodbye|good bye|bye|bye bye")
        add(.stayOn, "stay on|always stay on|keep listening|always listen|listen all the time|dont stop listening|never stop listening|keep the microphone on")
        add(.focus(""), "focus|focus mode|start focus mode|start focusing|help me focus|keep me focused")
        add(.stopFocus, "stop focusing|stop focus|stop focus mode|end focus|end focus mode|no more focus")
        for what in ["your menu", "the clear dive menu", "your settings", "the clear dive settings", "clear dive settings"] {
            add(.menu(""), "\(what)|open \(what)|show \(what)|show me \(what)")
        }
        add(.menu("What you can say"), "what can i say|what can i say to you|what can you do|what do you understand|show me what you can do|show me what i can say")
        add(.showNumbers, "show numbers|show the numbers|show me numbers|show me the numbers|numbers|number everything|show number")
        add(.hideNumbers, "hide numbers|hide the numbers|no numbers|numbers off|hide number")
        for what in ["window", "the window", "this window"] {
            add(.window(.full), "maximize \(what)|maximise \(what)|make \(what) fill the screen|make \(what) as big as possible")
            add(.window(.middle), "center \(what)|centre \(what)")
            for place in ["middle", "center", "centre"] { add(.window(.middle), "put \(what) in the \(place)|move \(what) to the \(place)") }
            add(.minimize, "minimize \(what)|minimise \(what)")
        }
        add(.window(.full), "maximize|maximise|fill the screen|make it fill the screen")
        add(.minimize, "minimize|minimise|minimize it|minimise it")
        for end in ["", " a bit", " a little"] {
            for thing in ["brightness", "the brightness", "screen brightness", "the screen brightness"] {
                add(.brighter, "turn \(thing) up\(end)|turn up \(thing)\(end)|\(thing) up\(end)")
                add(.dimmer, "turn \(thing) down\(end)|turn down \(thing)\(end)|\(thing) down\(end)")
            }
            add(.brighter, "make the screen brighter\(end)|make the screen\(end) brighter")
            add(.brighter, "\(end.isEmpty ? "" : "\(end.dropFirst()) ")brighter")
            add(.dimmer, "\(end.isEmpty ? "" : "\(end.dropFirst()) ")dimmer")
            add(.dimmer, "make the screen dimmer\(end)|make the screen\(end) dimmer|make the screen darker\(end)|make the screen\(end) darker|dim the screen\(end)")
        }

        add(.news, "how is it going|hows it going|how is the job going|hows the job going|how are the jobs going|status")
        add(.news, "how is the work going|hows the work going|how far is the job|how far is the work|how far are you with it")
        add(.stopWork, "stop the job|stop the jobs|stop all jobs|end the job|cancel the job|stop the work|stop working|stop working on it")
        add(.goOnWork, "go on with the job|go on with the jobs|go on with the work|go on working|continue the job|continue the work|resume the job|resume the work")

        for (spoken, n) in numbers {
            // "thirty" may become "thirty five", and "one" may become "one hundred".
            let isClosed = n == 100 || (n > 10 && n % 10 != 0)
            for lead in ["volume", "volume to", "volume at", "set volume to", "set the volume to", "turn the volume to",
                         "turn the volume up to", "turn the volume down to"] {
                add(.volume(n), closed: isClosed, "\(lead) \(spoken)|\(lead) \(spoken) percent")
            }
            if n > 0 { add(.undo(times: n), "undo \(spoken) times|undo \(spoken) time|and do \(spoken) times") }
            for lead in ["tab", "tab number", "open tab", "go to tab", "switch to tab"] where (1...9).contains(n) {
                add(.tab(n), "\(lead) \(spoken)")
            }
        }
        return table
    }()

    /// Every number up to a hundred, in digits and in words.
    private static let numbers: [String: Int] = {
        let speller = NumberFormatter()
        speller.locale = Locale(identifier: "en_US")
        speller.numberStyle = .spellOut
        var table = ["a hundred": 100, "hundred": 100]
        for n in 0...100 {
            table["\(n)"] = n
            table[speller.string(from: n as NSNumber)!.replacingOccurrences(of: "-", with: " ")] = n
        }
        return table
    }()

    // MARK: - Keys

    private static let modifiers = ["command": "cmd", "cmd": "cmd", "control": "ctrl", "ctrl": "ctrl",
                                    "option": "opt", "alt": "opt", "shift": "shift"]
    private static let keys: [String: String] = {
        var table = [
            "enter": "return", "return": "return", "escape": "escape", "esc": "escape", "tab": "tab",
            "space": "space", "space bar": "space", "spacebar": "space", "delete": "delete", "backspace": "delete",
            "up": "up", "down": "down", "left": "left", "right": "right", "up arrow": "up", "down arrow": "down",
            "left arrow": "left", "right arrow": "right", "page up": "pageup", "page down": "pagedown",
            "home": "home", "end": "end",
        ]
        for letter in "abcdefghijklmnopqrstuvwxyz" { table["\(letter)"] = "\(letter)" }
        for (spoken, n) in numbers where n < 10 { table[spoken] = "\(n)" }
        return table
    }()

    private static func chord(_ words: Words) -> Reading? {
        let isAsked = ["press", "hit"].contains(words.first?.plain)
        let rest = isAsked ? trimmed(words.dropFirst(), start: ["the"], end: ["key"]) : words
        let said = rest.filter { $0.plain != "+" }
        let held = said.prefix { modifiers[$0.plain] != nil }.compactMap { modifiers[$0.plain] }
        // "command S" is clear without "press", but "option two" may be an answer.
        guard isAsked || held.contains("cmd"), let key = keys[phrase(said.dropFirst(held.count))] else { return nil }
        let chord = ["cmd", "ctrl", "opt", "shift"].filter(held.contains) + [key]
        // Never early: "command T" may be on its way to "command tab".
        return Reading(command: .press(chord.joined(separator: "+")), isClosed: false)
    }

    // MARK: - Apps

    private static let openVerbs: Set = ["open", "open up", "launch", "go to", "switch to"]

    private static func app(_ words: Words, isApp: (String) -> Bool) -> Reading? {
        guard let n = [2, 1].first(where: { openVerbs.contains(phrase(words.prefix($0))) }) else { return nil }
        let name = words.dropFirst(n)
        if let end = name.dropLast().lastIndex(where: \.endsSentence) {
            // Two sentences are never a name, but the second one may be a stop.
            let next = read(words[(end + 1)...], isApp: isApp)
            return next?.command == .stop ? next : nil
        }
        let starts = name.first?.plain == "the" ? [name, name.dropFirst()] : [name]
        let names = starts + starts.filter { $0.last?.plain == "app" }.map { $0.dropLast() }
        return names.compactMap(heard).first(where: isApp).map { Reading(command: .open($0), isClosed: false) }
    }

    // MARK: - Focus

    /// What somebody can bring the keyboard to, or look at. Then it is no work, but a request for the AI.
    private static let places: Set = [
        "address", "app", "area", "bar", "bottom", "box", "browser", "button", "caret", "cell", "chat", "column", "comment", "cursor", "dialog", "dropdown", "editor",
        "field", "first", "form", "header", "icon", "image", "input", "item", "keyboard", "last", "left", "line", "link", "list", "menu", "message", "middle", "next",
        "one", "other", "page", "pane", "panel", "paragraph", "picture", "popup", "previous", "prompt", "result", "right", "row", "screen", "search", "second",
        "section", "sentence", "sidebar", "tab", "table", "terminal", "text", "textbox", "third", "title", "toolbar", "top", "video", "window", "word",
    ]

    /// "Focus on my essay". A second sentence, or something to do as well, is for the AI too.
    private static func focus(_ words: Words, isApp: (String) -> Bool) -> Reading? {
        guard ["focus on my", "focus on the"].contains(phrase(words.prefix(3))), !words.dropLast().contains(where: \.endsSentence),
              let name = heard(words.dropFirst(3)), !isApp(name), let task = heard(words.dropFirst(2)) else { return nil }
        let isElse = words.contains { ["and", "then"].contains($0.plain) || places.contains($0.plain) || $0.plain.last == "s" && places.contains(String($0.plain.dropLast())) }
        return isElse ? nil : Reading(command: .focus(task), isClosed: false)
    }

    private static let modelVerbs = Set(["use", "try", "go back to"] + ["switch", "change", "set"].flatMap { verb in
        ["to", "back to", "over to", "model to", "the model to", "the model back to"].map { "\(verb) \($0)" }
    })

    /// Comes after the apps, so that "switch to Cursor" stays one.
    private static func model(_ said: Words, isModel: (String) -> Bool) -> Command? {
        let asked = trimmed(trimmed(said, start: openers.union(["lets"])), end: closers.union(["instead"]))
        guard let n = [5, 4, 3, 2, 1].first(where: { modelVerbs.contains(phrase(asked.prefix($0))) }),
              let name = heard(asked.dropFirst(n)), isModel(name) else { return nil }
        return .model(name)
    }

    /// The words as they stand in the text.
    private static func heard(_ words: Words) -> String? {
        guard let first = words.first?.heard, let last = words.last?.heard else { return nil }
        return String(first.base[first.startIndex..<last.endIndex])
    }
}
