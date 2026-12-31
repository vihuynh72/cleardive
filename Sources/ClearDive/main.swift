import AppKit

// The app asks a copy of itself this way, because only a new process gets current answers.
if CommandLine.arguments.contains("--permissions") {
    print(Permissions.here().text)
    exit(0)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
