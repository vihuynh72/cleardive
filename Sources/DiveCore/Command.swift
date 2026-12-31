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
}
