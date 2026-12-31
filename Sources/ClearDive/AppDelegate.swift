import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchPanel?
    private var conversation: Conversation?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let notch = NotchPanel()
        let conversation = Conversation(notch: notch.model, setup: notch.setup)
        notch.onClick = conversation.toggle
        notch.setup.openIfNeeded()
        (self.notch, self.conversation) = (notch, conversation)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "water.waves.and.arrow.down",
                                     accessibilityDescription: "Clear Dive")
        let menu = NSMenu()
        menu.addItem(withTitle: "Set up…", action: #selector(openSetup), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Check my voice…", action: #selector(checkVoice), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit Clear Dive", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    func applicationWillTerminate(_ notification: Notification) {
        conversation?.close()
        ClaudeProcess.endAll()
    }

    @objc private func checkVoice() { conversation?.checkVoice() }

    @objc private func openSetup() {
        conversation?.close()
        notch?.setup.open()
    }
}
