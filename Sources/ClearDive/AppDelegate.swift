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
        notch.onDictate = { conversation.dictate() }
        notch.onType = conversation.type
        notch.field.onEnd = conversation.take(typed:)
        notch.setup.openIfNeeded()
        jobs.onNeed = Power.reopensApp
        jobs.resume()
        Recordings().removeOld()
        WorkLog().removeOld()

        let menu = StatusMenu(notch: notch.model, engines: engines, jobs: jobs, acts: .init(
            click: conversation.toggle, dictate: { conversation.dictate() }, type: conversation.type, checkVoice: conversation.checkVoice, doze: conversation.doze,
            setUp: notch.setup.open))
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusMenu.icon
        item.menu = menu.menu
        notch.menu = menu.menu
        (self.notch, self.conversation, self.menu, statusItem) = (notch, conversation, menu, item)
    }

    func applicationWillTerminate(_ notification: Notification) {
        conversation?.close()
        jobs.leave()
        ClaudeProcess.endAll()
    }
}
