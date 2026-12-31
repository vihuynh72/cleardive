import AppKit

/// The "Microphone" submenu. What is chosen there counts from the next time the app listens.
@MainActor
final class MicrophoneMenu: NSObject, NSMenuDelegate {
    let item = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")

    override init() {
        super.init()
        item.submenu = NSMenu()
        item.submenu?.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let all = InputDevice.all, chosen = UserDefaults.standard.string(forKey: InputDevice.setting)
        menu.removeAllItems()
        add("Automatic" + (InputDevice.pick(from: all, chosen: nil).map { ": \($0.name)" } ?? ""), nil, isOn: chosen == nil, to: menu)
        menu.addItem(.separator())
        for device in all { add(device.name, device.uid, isOn: device.uid == chosen, to: menu) }
    }

    private func add(_ title: String, _ uid: String?, isOn: Bool, to menu: NSMenu) {
        let item = menu.addItem(withTitle: title, action: #selector(choose), keyEquivalent: "")
        (item.target, item.representedObject, item.state) = (self, uid, isOn ? .on : .off)
    }

    @objc private func choose(_ item: NSMenuItem) { UserDefaults.standard.set(item.representedObject, forKey: InputDevice.setting) }
}
