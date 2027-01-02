import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchPanel?
    private var conversation: Conversation?
    private var statusItem: NSStatusItem?
    private let engines = Engines()
    private let jobs = Jobs()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let notch = NotchPanel(engines: engines, jobs: jobs)
        let conversation = Conversation(notch: notch.model, setup: notch.setup, engines: engines, jobs: jobs)
        notch.onClick = conversation.toggle
        notch.onDictate = { conversation.dictate() }
        notch.onType = conversation.type
        conversation.menuLine = notch.drawer.act(named:isLoose:)
        conversation.openMenu = notch.drawer.open
        notch.drawer.acts = .init(checkVoice: conversation.checkVoice, doze: conversation.doze, stayOn: conversation.stayOn, setUp: notch.setup.open)
        (notch.drawer.acts.focus, notch.drawer.acts.isFocused) = (conversation.switchFocus, { conversation.focus.isOn })
        notch.drawer.acts.askForKey = { provider in
            conversation.askForKey(provider) {
                notch.drawer.open()
                notch.drawer.go(to: .model)
            }
        }
        notch.onTyped = conversation.take(typed:)
        notch.setup.openIfNeeded()
        jobs.onNeed = Power.reopensApp
        jobs.resume()
        Recordings().removeOld()
        WorkLog().removeOld()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.icon
        item.button?.target = self
        item.button?.action = #selector(openDrawer)
        (self.notch, self.conversation, statusItem) = (notch, conversation, item)
    }

    @objc private func openDrawer() { notch?.drawer.toggle() }

    /// The notch without its lower right corner, and the corner out at work.
    static let icon = {
        let icon = NSImage(data: Data(#"""
            <svg xmlns="http://www.w3.org/2000/svg" width="18" height="18">
            <path d="M2 2H14V6H10V10H4Q2 10 2 8ZM12 12H16V14Q16 16 14 16H12Z"/></svg>
            """#.utf8))
        icon?.isTemplate = true
        icon?.accessibilityDescription = "Clear Dive"
        return icon
    }()

    func applicationWillTerminate(_ notification: Notification) {
        conversation?.close()
        jobs.leave()
        ClaudeProcess.endAll()
    }
}
