import AppKit

/// Asks for a key, and without a provider for another server, which also needs an address and a model.
@MainActor
enum KeyDialog {
    /// On a turn of its own. Asked for by voice, everything else on the main thread would stand still until somebody answers.
    static func ask(_ provider: String?, for engines: Engines) {
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { show(provider, for: engines) } }
    }

    private static func show(_ provider: String?, for engines: Engines) {
        let key = NSSecureTextField(), address = NSTextField(string: "https://"), model = NSTextField()
        (key.placeholderString, model.placeholderString) = ("Key", "Model")
        let fields = provider == nil ? [address, model, key] : [key], stack = NSStackView(views: fields)
        stack.orientation = .vertical
        stack.frame.size = CGSize(width: 260, height: 30 * fields.count)
        for field in fields { field.widthAnchor.constraint(equalToConstant: 260).isActive = true }
        let alert = NSAlert()
        alert.messageText = "Key for \(provider ?? "another server")"
        alert.informativeText = "It stays in the keychain of this Mac."
        alert.accessoryView = stack
        alert.window.initialFirstResponder = fields[0]
        for title in ["Save", "Cancel"] { alert.addButton(withTitle: title) }
        // An app without a menu bar has no Edit menu, and without one Command-V does nothing.
        let edit = NSMenuItem()
        edit.submenu = NSMenu(title: "Edit")
        edit.submenu?.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        NSApp.mainMenu = NSMenu()
        NSApp.mainMenu?.addItem(edit)
        NSApp.activate()
        // When something is wrong it comes back with what was typed.
        while alert.runModal() == .alertFirstButtonReturn {
            let typed = [address, model, key].map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
            do {
                if let provider { return try engines.keychain.save(typed[2], for: provider) }
                return try engines.addServer(at: typed[0], model: typed[1], key: typed[2])
            } catch { alert.informativeText = error.localizedDescription }
        }
    }
}
