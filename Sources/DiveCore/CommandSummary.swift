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
        case .press(let chord): "Pressed \((try? KeyChord(chord))?.signs ?? chord)"
        case .undo(let times): times == 1 ? "Undone" : "Undone \(times) times"
        case .redo: "Redone"
        case .playPause: "Play or pause"
        case .volumeUp: "Louder"
        case .volumeDown: "Quieter"
        case .volume(let percent): "Volume \(percent)"
        case .mute: "Muted"
        case .unmute: "Sound on"
        case .model(let name): "Switched to \(name)"
        case .news: "How it stands"
        case .stopWork: "Stopping the work"
        }
    }
}
