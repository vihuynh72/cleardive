import AppKit
import DiveCore

/// The "Model" submenu: who can do the work, in groups by what it costs, and the keys.
@MainActor
final class ModelMenu: NSObject, NSMenuDelegate {
    let item = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
    private let engines: Engines

    init(engines: Engines) {
        self.engines = engines
        super.init()
        item.submenu = NSMenu()
        item.submenu?.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        fill(menu)
        // Ollama or LM Studio may have been started or stopped since.
        Task { if await engines.refresh() { fill(menu) } }
    }

    private func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        let chosen = engines.chosen, groups = Dictionary(grouping: engines.all) {
            $0.kind == .claudePlan ? "Your Claude plan" : $0.isOnThisMac ? "On this Mac" : "With a key"
        }
        for title in ["Your Claude plan", "With a key", "On this Mac"] where groups[title] != nil {
            menu.addItem(.sectionHeader(title: title))
            for engine in groups[title]! { menu.add(engine.name, isOn: engine == chosen) { [engines] in try? engines.choose(engine) } }
        }
        menu.addItem(.separator())
        if chosen.kind == .server, !chosen.isOnThisMac {
            menu.add("May see pictures of my screen", isOn: engines.maySeeScreen) { [engines] in engines.toggleSight() }
        }
        for provider in ["Claude API", "OpenAI"] { menu.add("Add a key for \(provider)…") { [weak self] in self?.askForKey(provider) } }
        menu.add("Add another server…") { [weak self] in self?.askForKey(nil) }
        for provider in engines.providers { menu.add("Remove key for \(provider)") { [engines] in engines.removeKey(for: provider) } }
    }

    /// Without a provider it is for another server, which also needs an address and a model.
    private func askForKey(_ provider: String?) {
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
