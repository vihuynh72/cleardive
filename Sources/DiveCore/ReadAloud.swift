/// Commands to read aloud, with what each of them has to mean. They show how well a voice is understood.
public enum ReadAloud {
    public static let commands: [(say: String, means: Command)] = [
        ("Scroll down", .scroll(.down, .normal)), ("Scroll up", .scroll(.up, .normal)),
        ("Scroll down a bit", .scroll(.down, .bit)), ("Scroll up a little", .scroll(.up, .bit)),
        ("Scroll down a page", .scroll(.down, .page)), ("Page down", .scroll(.down, .page)),
        ("Scroll right", .scroll(.right, .normal)), ("Go down", .scroll(.down, .normal)),
        ("Keep scrolling", .keepScrolling(.down)), ("Faster", .faster), ("Slower", .slower), ("Stop", .stop),
        ("Keep scrolling up", .keepScrolling(.up)), ("Okay, stop", .stop), ("Wait", .stop), ("Hold on", .stop),
        ("Stop scrolling", .stop), ("That's enough", .stop),
        ("Go to the top", .top), ("Scroll to the bottom", .bottom), ("Back to the top", .top),
        ("Open Safari", .open("Safari")), ("Open Messages", .open("Messages")), ("Go to Notes", .open("Notes")),
        ("Switch to Chrome", .open("Chrome")), ("Open the App Store", .open("App Store")),
        ("Open System Settings", .open("System Settings")), ("Launch Terminal", .open("Terminal")),
        ("Open Finder", .open("Finder")), ("Switch to VS Code", .open("VS Code")), ("Last app", .lastApp),
        ("Next tab", .nextTab), ("Previous tab", .previousTab), ("New tab", .newTab), ("Close tab", .closeTab),
        ("Reopen the tab", .reopenTab), ("Tab three", .tab(3)), ("Go to tab two", .tab(2)),
        ("Go back", .back), ("Go forward", .forward),
        ("Put the window on the left", .window(.left)), ("Maximize the window", .window(.full)), ("Turn the brightness down", .dimmer),
        ("Press enter", .press("return")), ("Press escape", .press("escape")), ("Press space", .press("space")),
        ("Press command S", .press("cmd+s")), ("Press command shift T", .press("cmd+shift+t")), ("Hit delete", .press("delete")),
        ("Undo", .undo(times: 1)), ("Undo that", .undo(times: 1)), ("Undo three times", .undo(times: 3)), ("Redo", .redo),
        ("Play", .playPause), ("Pause", .playPause), ("Pause the video", .playPause),
        ("Volume up", .volumeUp), ("Turn it down", .volumeDown), ("Volume forty", .volume(40)),
        ("Set the volume to thirty five", .volume(35)), ("Mute", .mute), ("Unmute", .unmute),
        ("Stop everything", .stop),
    ]
}
