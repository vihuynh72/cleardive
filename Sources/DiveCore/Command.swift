/// Something said that can be done without working out what was meant.
public enum Command: Equatable, Sendable {
    public enum Direction: String, CaseIterable, Sendable {
        case up, down, left, right
    }

    public enum Distance: Sendable {
        case bit, normal, page
    }

    case stop
    case scroll(Direction, Distance)
    /// Only up or down.
    case keepScrolling(Direction)
    case faster, slower
    case top, bottom
    /// The name of an app on this Mac, as it was heard, so its capitals may differ.
    case open(String)
    case lastApp
    case nextTab, previousTab, newTab, closeTab, reopenTab
    /// 1 to 9.
    case tab(Int)
    case back, forward
    /// A key or chord such as "return" or "cmd+shift+s", with modifiers in the order cmd, ctrl, opt, shift.
    /// Named keys are return, escape, tab, space, delete, up, down, left, right, pageup, pagedown, home and end.
    case press(String)
    case undo(times: Int)
    case redo
    case playPause
    case volumeUp, volumeDown
    /// 0 to 100.
    case volume(Int)
    case mute, unmute
    /// An AI model, by the name that was heard.
    case model(String)
    /// About the work that goes on by itself: how it stands, that it should stop, or go on again.
    case news, stopWork, goOnWork

    /// What a sentence means that two recognizers have heard. The first one counts, and the second one helps where
    /// it understood nothing. On a single letter they have to agree, because an E for a T presses the wrong key.
    public static func agreed(_ first: Command?, _ second: Command?) -> Command? {
        guard let first else { return second?.isOneLetter == true ? nil : second }
        return first.isOneLetter && first != second ? nil : first
    }

    /// B, D, E, P, T and V sound alike.
    public var isOneLetter: Bool {
        guard case .press(let chord) = self, let key = chord.split(separator: "+").last else { return false }
        return key.count == 1 && key.first!.isLetter
    }
}
