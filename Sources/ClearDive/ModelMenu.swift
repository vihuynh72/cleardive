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
        for provider in ["Claude API", "OpenAI"] { menu.add("Add a key for \(provider)…") { [engines] in KeyDialog.ask(provider, for: engines) } }
        menu.add("Add another server…") { [engines] in KeyDialog.ask(nil, for: engines) }
        for provider in engines.providers { menu.add("Remove key for \(provider)") { [engines] in engines.removeKey(for: provider) } }
    }
}
