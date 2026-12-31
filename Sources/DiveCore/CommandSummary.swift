extension Command {
    /// What the notch says while the command is carried out.
    public var summary: String {
        switch self {
        case .stop: "Stopped"
        case .scroll(let direction, _): "Scrolled \(direction)"
        case .keepScrolling(let direction): "Scrolling \(direction)"
        case .faster: "Faster"
        case .slower: "Slower"
        case .top: "Top"
        case .bottom: "Bottom"
        case .open(let name): "Opening \(name)"
        case .lastApp: "Last app"
        case .nextTab: "Next tab"
        case .previousTab: "Previous tab"
        case .newTab: "New tab"
        case .closeTab: "Closed the tab"
        case .reopenTab: "Reopened the tab"
        case .tab(let number): "Tab \(number)"
        case .back: "Back"
        case .forward: "Forward"
        case .press(let chord): "Pressed \(Self.signs(of: chord))"
        case .undo(let times): times == 1 ? "Undone" : "Undone \(times) times"
        case .redo: "Redone"
        case .playPause: "Play or pause"
        case .volumeUp: "Louder"
        case .volumeDown: "Quieter"
        case .volume(let percent): "Volume \(percent)"
        case .mute: "Muted"
        case .unmute: "Sound on"
        }
    }

    /// The way menus write it: ⇧⌘S for "cmd+shift+s".
    private static func signs(of chord: String) -> String {
        let keys = chord.split(separator: "+").map(String.init)
        let held = [("ctrl", "⌃"), ("opt", "⌥"), ("shift", "⇧"), ("cmd", "⌘")].filter { keys.dropLast().contains($0.0) }
        return held.map(\.1).joined() + (keys.last ?? "").capitalized
    }
}
