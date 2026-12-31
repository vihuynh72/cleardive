extension Command {
    /// What the notch says for it. There is room for one short word beside the camera.
    public var word: String {
        switch self {
        // The notch opens for these, because there is more to say.
        case .stop, .stopWork, .goOnWork, .model, .news, .menu: summary
        case .scroll(let direction, _), .keepScrolling(let direction): direction.rawValue.capitalized
        case .faster: "Faster"
        case .slower: "Slower"
        case .top: "Top"
        case .bottom: "End"
        case .open: "Open"
        case .lastApp: "Last"
        case .nextTab: "Next"
        case .previousTab: "Prev"
        case .newTab: "New"
        case .closeTab: "Close"
        case .reopenTab: "Again"
        case .tab(let number): "Tab \(number)"
        case .back: "Back"
        case .forward: "Ahead"
        case .press("escape"): "Esc"
        case .press("delete"): "Delete"
        case .press("pageup"), .press("pagedown"): "Page"
        case .press(let chord): (try? KeyChord(chord))?.signs ?? chord
        case .undo: "Undo"
        case .redo: "Redo"
        // One key does both, and it does not say which one it was.
        case .playPause: "⏯\u{FE0E}"
        case .window(.top): "Upper"
        case .window(.bottom): "Lower"
        case .window(.full): "Fill"
        case .window(let place): place.rawValue.capitalized
        case .minimize: "Away"
        case .showNumbers, .number: "Pick"
        case .hideNumbers: "Gone"
        case .pick(let number, _, _): "\(number)"
        case .brighter: "Bright"
        case .dimmer: "Dim"
        case .volumeUp: "Louder"
        case .volumeDown: "Softer"
        case .volume(let percent): "\(percent) %"
        case .mute: "Mute"
        case .unmute: "Sound"
        }
    }

    /// The same in full, where there is room for it.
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
        case .window(.full): "The window fills the screen"
        case .window(.middle): "The window is in the middle"
        case .window(let place): "The window is \(["left", "right"].contains(place.rawValue) ? "on the" : "at the") \(place)"
        case .minimize: "Minimized"
        case .showNumbers, .number: "Showing numbers"
        case .hideNumbers: "Numbers gone"
        case .pick(let number, _, _): "Clicked number \(number)"
        case .brighter: "Brighter"
        case .dimmer: "Dimmer"
        case .volumeUp: "Louder"
        case .volumeDown: "Quieter"
        case .volume(let percent): "Volume \(percent)"
        case .mute: "Muted"
        case .unmute: "Sound on"
        case .model(let name): "Switched to \(name)"
        case .menu(let name): name.isEmpty ? "The menu" : name
        case .news: "How it stands"
        case .stopWork: "Stopping the work"
        case .goOnWork: "Going on with the work"
        }
    }
}
