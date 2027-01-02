extension Command {
    /// The keys that do this in most Mac apps. Nil for a command that needs more than keys.
    // shortcut: code editors use some of these for other things, such as cmd+[ for outdent;
    // press the app's own menu items once the app can read menus.
    public var keys: [String]? {
        switch self {
        // Home and End scroll. Command with an arrow would move the cursor, and leave the folder in Finder.
        case .top: ["home"]
        case .bottom: ["end"]
        case .nextTab: ["ctrl+tab"]
        case .previousTab: ["ctrl+shift+tab"]
        case .newTab: ["cmd+t"]
        case .closeTab: ["cmd+w"]
        case .reopenTab: ["cmd+shift+t"]
        case .tab(let number): ["cmd+\(number)"]
        case .back: ["cmd+["]
        case .forward: ["cmd+]"]
        case .press(let chord): [chord]
        case .undo(let times): Array(repeating: "cmd+z", count: min(times, 20))
        case .redo: ["cmd+shift+z"]
        case .playPause: ["play pause"]
        case .minimize: ["cmd+m"]
        // One press is a sixteenth of the range, which is hard to see or to hear.
        case .brighter: ["brightness up", "brightness up"]
        case .dimmer: ["brightness down", "brightness down"]
        case .volumeUp: ["volume up", "volume up"]
        case .volumeDown: ["volume down", "volume down"]
        case .screenshot: ["cmd+shift+3"]
        case .lock: ["ctrl+cmd+q"]
        case .stop, .scroll, .keepScrolling, .faster, .slower, .open, .lastApp, .window, .showNumbers, .number, .hideNumbers, .pick, .volume, .mute, .unmute, .model, .menu, .news, .stopWork, .goOnWork, .sleep, .wifi, .dark, .rest, .stayOn, .focus, .stopFocus: nil
        }
    }
}
