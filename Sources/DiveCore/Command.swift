import CoreGraphics

/// Something said that can be done without working out what was meant.
public enum Command: Equatable, Sendable {
    public enum Direction: String, CaseIterable, Sendable {
        case up, down, left, right
    }

    public enum Distance: Sendable {
        case bit, normal, page
    }

    /// Where a window can go on its screen.
    public enum Place: String, CaseIterable, Sendable {
        case left, right, top, bottom, full, middle

        /// Its frame there. `area` is the screen without the menu bar and the Dock, and `size` how large the window is now.
        public func frame(in area: CGRect, size: CGSize) -> CGRect {
            let half = CGSize(width: (area.width / 2).rounded(.down), height: (area.height / 2).rounded(.down))
            return switch self {
            case .left: CGRect(x: area.minX, y: area.minY, width: half.width, height: area.height)
            case .right: CGRect(x: area.maxX - half.width, y: area.minY, width: half.width, height: area.height)
            case .top: CGRect(x: area.minX, y: area.minY, width: area.width, height: half.height)
            case .bottom: CGRect(x: area.minX, y: area.maxY - half.height, width: area.width, height: half.height)
            case .full: area
            case .middle: CGRect(x: max(area.minX, area.midX - size.width / 2), y: max(area.minY, area.midY - size.height / 2),
                                 width: min(size.width, area.width), height: min(size.height, area.height))
            }
        }
    }

    case stop
    case scroll(Direction, Distance)
    /// Only up or down.
    case keepScrolling(Direction, isSlow: Bool = false)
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
    /// The window in front.
    case window(Place), minimize
    /// A number on everything that can be clicked, and a click on one of them.
    case showNumbers, hideNumbers, pick(Int, button: MouseButton = .left, count: Int = 1)
    /// The same only on what a request like "click Reply" calls by name.
    case number(String)
    case brighter, dimmer
    case volumeUp, volumeDown
    /// 0 to 100.
    case volume(Int)
    case mute, unmute
    case screenshot, lock, sleep
    /// Without Wi-Fi no model could be asked to switch it on again.
    case wifi(Bool)
    /// The dark look of macOS.
    case dark(Bool)
    /// Nothing more is wanted, so the microphone closes.
    case rest
    /// From now on the microphone stays open until the person closes it.
    case stayOn
    /// Brings the person back whenever they leave their work, which is "my essay" or nothing in particular. And no longer.
    case focus(String), stopFocus
    /// An AI model, by the name that was heard.
    case model(String)
    /// A line of the app's own menu, by its name. Without one it opens.
    case menu(String)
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
