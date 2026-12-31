/// One line of a model's answer: something to do, or something to say about the work.
public enum Step: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        /// A control in the numbered list, counted from 1.
        case control(Int)
        /// A place in the picture, in its pixels, for what is not in the list.
        case place(x: Int, y: Int)
    }

    case click(Target, button: MouseButton = .left, count: Int = 1)
    case drag(Target, Target)
    /// Into whatever has the keyboard.
    case type(String)
    case key(KeyChord)
    /// `amount` is in notches of about a fifth of the window. Without a target it is the middle of the window.
    case scroll(Command.Direction, amount: Int, at: Target? = nil)
    /// An app by its name, or a web address.
    case open(String)
    /// The step after this one sends, pays, or deletes for good.
    case careful
    /// The plan ends here until the model has seen the screen again.
    case look
    /// A few words for the person, while the work goes on.
    case say(String)
    /// The work cannot go on without an answer.
    case ask(String)
    /// The request is finished. A few words on the result.
    case done(String)
    /// What was heard was not meant for the computer.
    case ignore
    /// What the person must have said, where the words were misheard.
    case heard(String)
    /// A name or a word to remember, because it was misheard and is now known.
    case learn(String)
    /// Work on one of the person's projects that goes on by itself, also when they leave. The wish "stop" ends it.
    case work(project: String, wish: String)
}
