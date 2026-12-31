import Testing
@testable import DiveCore

@Suite struct CommandKeysTests {
    @Test func everyCommandWithKeysCanBePressed() throws {
        let commands: [Command] = [
            .top, .bottom, .nextTab, .previousTab, .newTab, .closeTab, .reopenTab, .tab(3), .back, .forward,
            .press("cmd+shift+s"), .undo(times: 3), .redo, .playPause, .volumeUp, .volumeDown,
        ]
        for command in commands {
            for key in try #require(command.keys) { _ = try KeyChord(key) }
        }
        #expect(Command.undo(times: 3).keys?.count == 3)
        #expect(Command.undo(times: 500).keys?.count == 20)
        #expect(Command.stop.keys == nil)
    }

    @Test func writesKeysTheWayMenusDo() {
        #expect(Command.press("cmd+shift+s").summary == "Pressed ⇧⌘S")
        #expect(Command.press("return").summary == "Pressed Return")
        #expect(Command.press("cmd+opt+left").summary == "Pressed ⌥⌘Left")
    }
}

@Suite struct AppNamesTests {
    static let installed = [
        "Google Chrome", "System Settings", "System Information", "Visual Studio Code", "Microsoft Word", "Microsoft Excel",
        "Pages Creator Studio", "Numbers Creator Studio", "Disney+", "WhatsApp", "FaceTime", "VoiceMemos", "zoom.us", "TV",
        "ChatGPT", "ChatGPT Classic", "-",
    ]
    let apps = AppNames(installed.map { ($0, $0) })

    @Test(arguments: [
        ("google chrome", "Google Chrome"), ("Chrome.", "Google Chrome"), ("settings", "System Settings"),
        ("VS Code", "Visual Studio Code"), ("versus code", "Visual Studio Code"), ("Word", "Microsoft Word"), ("pages", "Pages Creator Studio"),
        ("Disney+", "Disney+"), ("what's app", "WhatsApp"), ("Face Time", "FaceTime"), ("voice memos", "VoiceMemos"),
        ("Zoom", "zoom.us"), ("Apple TV", "TV"), ("chat GPT", "ChatGPT"),
    ])
    func finds(said: String, app: String) { #expect(apps[said] == app) }

    /// The menu bar shows another name than the file has.
    @Test func anAppCanHaveSeveralNames() {
        let apps = AppNames([("Paradise", "Superset"), ("OBS Studio", "OBS"), ("Notes", "Other"),
                             ("Superset", "Superset"), ("OBS", "OBS"), ("Notes", "Notes")])
        #expect(apps["paradise"] == "Superset" && apps["superset"] == "Superset")
        #expect(apps["OBS Studio"] == "OBS" && apps["studio"] == "OBS" && apps["notes"] == "Notes")
    }

    @Test(arguments: ["source software is great", "sleep", "Microsoft", "system", "creator studio", "Disney", "apple", "", "?"])
    func refuses(said: String) { #expect(apps[said] == nil) }
}
