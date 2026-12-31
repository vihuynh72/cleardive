import AppKit

// The app asks a copy of itself this way, because only a new process gets current answers.
if CommandLine.arguments.contains("--permissions") {
    print(Permissions.here().text)
    exit(0)
}

// macOS starts this every five minutes while a job goes on, see Power.swift. It opens the very app that it lies in, because
// there can be others with the same name. One that is running takes no notice.
if CommandLine.arguments.contains("--reopen") {
    let open = Process()
    (open.executableURL, open.arguments) = (URL(filePath: "/usr/bin/open"), ["-g", Bundle.main.bundlePath])
    try open.run()
    open.waitUntilExit()
    exit(open.terminationStatus)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
