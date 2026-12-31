import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchPanel?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        notch = NotchPanel()
        notch?.setup.openIfNeeded()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "water.waves.and.arrow.down",
                                     accessibilityDescription: "Clear Dive")
        let menu = NSMenu()
        menu.addItem(withTitle: "Set up…", action: #selector(openSetup), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit Clear Dive", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    @objc private func openSetup() { notch?.setup.open() }
}
