import Foundation

/// One line of a model's answer: something to do, or something to say about the work.
public enum Step: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        /// A control in the numbered list, counted from 1.
        case control(Int)
        /// A place in the picture, in its pixels, for what is not in the list.
        case place(x: Int, y: Int)
    }

    /// Who answers a question while the work goes on.
    public enum Helper: Equatable, Sendable {
        /// A stronger model that sees the screen too. The model can ask for more thought than the loop would.
        case thinker(Effort = .medium)
        /// Reads in the person's own notes, mail, calendar and files, and on the web.
        case finder
        /// Knows the weather and the rates of currencies, as in "weather Portland, Maine" and "rate 100 EUR USD".
        case almanac

        var sees: Bool { if case .thinker = self { true } else { false } }
    }

    /// `holding` opens a link in a new tab, or adds to what is selected.
    case click(Target, button: MouseButton = .left, count: Int = 1, holding: Modifiers = [])
    /// Clicks what has this name as soon as it has come up, such as a choice in a popup that was opened just now.
    case choose(String)
    /// Takes something from the menu bar of the app, as in ["File", "Export as PDF"].
    case menu([String])
    /// Clicks whatever looks like the place of the last click, wherever it shows up, so many times at most.
    case again(Int)
    case drag(Target, Target)
    /// Into whatever has the keyboard.
    case type(String)
    case key(KeyChord)
    /// `amount` is in notches of about a fifth of the window. Without a target it is the middle of the window.
    case scroll(Command.Direction, amount: Int, at: Target? = nil)
    /// An app by its name, or a web address.
    case open(String)
    /// Puts the window in front somewhere on its screen.
    case window(Command.Place)
    /// The step after this one sends, pays, or deletes for good. In words, what is about to happen.
    case careful(String)
    /// The plan ends here until the model has seen the screen again.
    case look
    /// Like a look, and the whole text of the page or document in front comes with it.
    case read
    /// What it is doing, for the person: first the whole task, and later the part it is at.
    case say(String)
    /// Reads it to the person, with the voice of the app.
    case aloud(String)
    /// The work cannot go on without an answer. With the likely ones.
    case ask(String, [String])
    /// Only the person can do the next thing, such as Touch ID or a password. What to do.
    case hands(String)
    /// How hard the request is, in the eyes of the one that begins with it.
    case level(Level)
    /// What the next conversation has to know, when this one has become too long.
    case note(String)
    /// The request is finished. A few words on the result.
    case done(String)
    /// What was heard was not meant for the computer.
    case ignore
    /// What the person must have said, where the words were misheard.
    case heard(String)
    /// A name or a word to remember, because it was misheard and is now known.
    case learn(String)
    case consult(Helper, String)
    /// The text that came with the newest answer of a helper. Nil until the loop has filled it in.
    case paste(Answer.Text? = nil)
    /// Makes that text a document of this name, and opens it.
    case save(String, Answer.Text? = nil)
    /// Something that the person has said about themselves, to know it from now on.
    case remember(String)
    /// From here on, what the person says is text for whatever has the keyboard.
    case dictate
    /// Onto the person's list of reminders, or another list of theirs. Without an hour it is for the whole day.
    case remind(String, at: DateComponents? = nil, list: String? = nil)
    /// Work on one of the person's projects that goes on by itself, also when they leave. The wish "stop" ends it.
    case work(project: String, wish: String)
}
