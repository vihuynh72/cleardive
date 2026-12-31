import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchPanel?
    private var conversation: Conversation?
    private var statusItem: NSStatusItem?
    private let engines = Engines()
    private let jobs = Jobs()
    private lazy var models = ModelMenu(engines: engines)
    private let microphones = MicrophoneMenu()
    private lazy var work = JobMenu(jobs: jobs)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let notch = NotchPanel()
        let conversation = Conversation(notch: notch.model, setup: notch.setup, engines: engines, jobs: jobs)
        notch.onClick = conversation.toggle
        notch.onSecondClick = conversation.type
        notch.field.onEnd = conversation.take(typed:)
        notch.setup.openIfNeeded()
        jobs.resume()
        (self.notch, self.conversation) = (notch, conversation)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "water.waves.and.arrow.down",
                                     accessibilityDescription: "Clear Dive")
        let menu = NSMenu()
        menu.addItem(work.item)
        menu.addItem(models.item)
        menu.addItem(microphones.item)
        menu.addItem(withTitle: "Type a request…", action: #selector(typeRequest), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Set up…", action: #selector(openSetup), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Check my voice…", action: #selector(checkVoice), keyEquivalent: "").target = self
        menu.addItem(withTitle: "My words…", action: #selector(openWords), keyEquivalent: "").target = self
        Recordings().removeOld()
        let recordings = menu.addItem(withTitle: "Keep recordings for 3 days", action: #selector(keepRecordings), keyEquivalent: "")
        recordings.target = self
        recordings.state = Recordings().isOn ? .on : .off
        menu.addItem(withTitle: "Quit Clear Dive", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    func applicationWillTerminate(_ notification: Notification) {
        conversation?.close()
        jobs.leave()
        ClaudeProcess.endAll()
    }

    /// Switching it off also deletes what is there.
    @objc private func keepRecordings(_ item: NSMenuItem) {
        let isOn = item.state == .off
        item.state = isOn ? .on : .off
        UserDefaults.standard.set(isOn, forKey: Recordings.setting)
        if !isOn { Recordings().removeOld(before: .distantFuture) }
    }

    /// In a text editor, because it is a plain list that the person may change as they like.
    @objc private func openWords() {
        let words = Words()
        if !FileManager.default.fileExists(atPath: words.file.path) { try? Data().write(to: words.file) }
        NSWorkspace.shared.open(words.file)
    }

    @objc private func typeRequest() { conversation?.type() }

    @objc private func checkVoice() { conversation?.checkVoice() }

    @objc private func openSetup() { notch?.setup.open() }
}
