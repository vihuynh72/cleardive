import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchPanel?
    private var conversation: Conversation?
    private var menu: StatusMenu?
    private var statusItem: NSStatusItem?
    private let engines = Engines()
    private let jobs = Jobs()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let notch = NotchPanel()
        let conversation = Conversation(notch: notch.model, setup: notch.setup, engines: engines, jobs: jobs)
        notch.onClick = conversation.toggle
        notch.onSecondClick = conversation.type
        notch.field.onEnd = conversation.take(typed:)
        notch.setup.openIfNeeded()
        jobs.resume()
        Recordings().removeOld()

        let menu = StatusMenu(notch: notch.model, engines: engines, jobs: jobs, acts: .init(
            click: conversation.toggle, type: conversation.type, checkVoice: conversation.checkVoice, setUp: notch.setup.open))
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "water.waves.and.arrow.down",
                                     accessibilityDescription: "Clear Dive")
        item.menu = menu.menu
        (self.notch, self.conversation, self.menu, statusItem) = (notch, conversation, menu, item)
    }

    func applicationWillTerminate(_ notification: Notification) {
        conversation?.close()
        jobs.leave()
        ClaudeProcess.endAll()
    }
}
