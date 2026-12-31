import AppKit

/// The "Voice" submenu: what the app listens with, the words it knows, and how well it hears.
@MainActor
final class VoiceMenu: NSObject, NSMenuDelegate {
    let item = NSMenuItem(title: "Voice", action: nil, keyEquivalent: "")
    private let check: () -> Void, doze: () -> Void

    /// `doze` is called when the person has changed whether "Clear Dive" opens the microphone.
    init(check: @escaping () -> Void, doze: @escaping () -> Void) {
        (self.check, self.doze) = (check, doze)
        super.init()
        item.submenu = NSMenu()
        item.submenu?.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let wakes = UserDefaults.standard.bool(forKey: Listener.setting)
        menu.add("Listen for “Clear Dive”", isOn: wakes) { [doze] in
            UserDefaults.standard.set(!wakes, forKey: Listener.setting)
            doze()
        }
        if wakes {
            let isOn = Mouth.isWanted
            menu.add("Answer aloud when called", isOn: isOn) { UserDefaults.standard.set(!isOn, forKey: Mouth.setting) }
        }
        menu.addItem(.separator())
        let microphone = menu.addItem(withTitle: "Microphone", action: nil, keyEquivalent: "")
        microphone.badge = InputDevice.current.map { NSMenuItemBadge(string: $0.name.replacing(" Microphone", with: "")) }
        microphone.submenu = microphones()
        menu.add("My words…") { edit(Words().file) }
        menu.add("Check my voice…", act: check)
        let isOn = Recordings().isOn
        menu.add("Keep recordings for 3 days", isOn: isOn) {
            UserDefaults.standard.set(!isOn, forKey: Recordings.setting)
            // Switching it off also deletes what is there.
            if isOn { Recordings().removeOld(before: .distantFuture) }
        }
    }

    /// What is chosen here counts from the next time the app listens.
    private func microphones() -> NSMenu {
        let menu = NSMenu(), all = InputDevice.all, chosen = UserDefaults.standard.string(forKey: InputDevice.setting)
        func add(_ title: String, _ uid: String?) {
            menu.add(title, isOn: uid == chosen) { UserDefaults.standard.set(uid, forKey: InputDevice.setting) }
        }
        add("Automatic" + (InputDevice.pick(from: all, chosen: nil).map { ": \($0.name)" } ?? ""), nil)
        menu.addItem(.separator())
        for device in all { add(device.name, device.uid) }
        return menu
    }
}
