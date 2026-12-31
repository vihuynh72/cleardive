import AppKit
import Combine
import DiveCore

/// The menu in the menu bar: what is going on, the jobs, what was done today, and the settings with their values.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    /// What a click on the notch does, and the other things that its lines call.
    struct Acts { let click, type, checkVoice, setUp: () -> Void }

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

    let menu = NSMenu()
    private let notch: NotchModel, engines: Engines, log: WorkLog, acts: Acts
    private let jobs: JobMenu, models: ModelMenu, voice: VoiceMenu
    /// Since when it has been at work. Nil when it is not.
    private var began: Date?
    private var watch: AnyCancellable?

    init(notch: NotchModel, engines: Engines, jobs: Jobs, log: WorkLog = WorkLog(), acts: Acts) {
        (self.notch, self.engines, self.log, self.acts) = (notch, engines, log, acts)
        (self.jobs, models, voice) = (JobMenu(jobs: jobs), ModelMenu(engines: engines), VoiceMenu(check: acts.checkVoice))
        super.init()
        menu.delegate = self
        watch = notch.$state.map { switch $0 { case .working, .steppedBack, .asking: true; default: false } }.removeDuplicates()
            .sink { [weak self] in self?.began = $0 ? .now : nil }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let began {
            let title = notch.spoken
            menu.addItem(withTitle: (title.prefix(1).uppercased() + title.dropFirst()).short, action: nil, keyEquivalent: "")
                .badge = NSMenuItemBadge(string: Self.clock(Int(-began.timeIntervalSinceNow)))
            // It can have finished while the menu was open, and then a click would open the microphone.
            menu.add("Stop", value: "esc esc") { [weak self] in if self?.began != nil { self?.acts.click() } }
            menu.addItem(.separator())
        }
        let isListening = if case .listening = notch.state { true } else { false }
        let talk = menu.add("Talk", isOn: isListening, act: acts.click)
        if began != nil { talk.action = nil }
        menu.add("Type…", act: acts.type)

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Jobs"))
        jobs.fill(menu)

        let requests = log.today()
        if !requests.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "Today"))
            for (request, end) in requests.compactMap({ request in request.end.map { (request, $0) } }).suffix(3).reversed() {
                menu.add(end.text.short, value: end.time.clock) { Self.show([request]) }
            }
            menu.add("All of today…") { Self.show(requests.reversed()) }
        }

        menu.addItem(.separator())
        models.item.badge = NSMenuItemBadge(string: engines.chosen.name)
        menu.addItem(models.item)
        menu.addItem(voice.item)
        menu.add("About me…") { edit(AboutMe().file) }
        menu.add("Permissions…", act: acts.setUp)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Clear Dive", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }

    /// Such as 12 s, 1:04 and 2 h 10.
    private static func clock(_ seconds: Int) -> String {
        let small = String(format: "%02d", (seconds < 3600 ? seconds : seconds / 60) % 60)
        return seconds < 60 ? "\(seconds) s" : seconds < 3600 ? "\(seconds / 60):\(small)" : "\(seconds / 3600) h \(small)"
    }

    /// In a text editor, where it can be searched and copied.
    private static func show(_ requests: [PastRequest]) {
        let file = FileManager.default.temporaryDirectory.appending(path: "Today.txt")
        try? requests.map(\.text).joined(separator: "\n\n").write(to: file, atomically: true, encoding: .utf8)
        NSWorkspace.shared.open(file)
    }
}

/// In a text editor, because it is a plain list that the person may change as they like.
@MainActor func edit(_ file: URL) {
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    if !FileManager.default.fileExists(atPath: file.path) { try? Data().write(to: file) }
    NSWorkspace.shared.open(file)
}

@MainActor extension NSMenu {
    /// Adds a line that carries what it does, with its value at the right.
    @discardableResult
    func add(_ title: String, isOn: Bool = false, value: String? = nil, act: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = addItem(withTitle: title, action: #selector(Doer.run), keyEquivalent: "")
        (item.target, item.representedObject, item.state) = (Doer.one, act, isOn ? .on : .off)
        item.badge = value.map { NSMenuItemBadge(string: $0) }
        return item
    }
}

@MainActor private final class Doer: NSObject {
    static let one = Doer()
    @objc func run(_ item: NSMenuItem) { (item.representedObject as? @MainActor () -> Void)?() }
}

private extension String {
    /// One line, and not a long one, because a menu grows as wide as its longest line.
    var short: String {
        let line = split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > 38 ? line.prefix(36) + "…" : line
    }
}
