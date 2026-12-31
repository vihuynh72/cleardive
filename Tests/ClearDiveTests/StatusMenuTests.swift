import AppKit
import DiveCore
import Testing
@testable import ClearDive

@MainActor @Suite final class StatusMenuTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "menu-\(UUID())")
    private let notch = NotchModel()
    private var called: [String] = []
    private lazy var log = WorkLog(folder: folder)
    private lazy var menu = StatusMenu(
        notch: notch, engines: Engines(defaults: UserDefaults(suiteName: folder.lastPathComponent)!, keychain: Keychain(service: "app.cleardive.tests.none")),
        jobs: Jobs(folder: folder.appending(path: "jobs"), projects: { [] }), log: log,
        acts: .init(click: { [unowned self] in called.append("click") }, dictate: { [unowned self] in called.append("dictate") }, type: { [unowned self] in called.append("type") },
                    checkVoice: { [unowned self] in called.append("check") }, doze: {}, setUp: { [unowned self] in called.append("set up") }))

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// What it shows when it opens, with a line for each group.
    private func titles(of list: NSMenu? = nil) -> [String] {
        let list = list ?? menu.menu
        list.delegate?.menuNeedsUpdate?(list)
        return list.items.map { $0.isSeparatorItem ? "-" : $0.title.isEmpty ? $0.attributedTitle!.string : $0.title }
    }

    private func press(_ title: String, in list: NSMenu? = nil) throws {
        let item = try #require((list ?? menu.menu).item(withTitle: title))
        _ = item.target?.perform(item.action, with: item)
    }

    @Test func everythingHasItsPlace() throws {
        // Without its picture nobody would find the menu.
        #expect(StatusMenu.icon?.size == CGSize(width: 18, height: 18) && StatusMenu.icon?.isTemplate == true)
        #expect(titles() == ["Talk", "Dictate", "Type…", "-", "Jobs", "Say “work on”, the project and your wish", "-", "Model",
                             "Voice", "About me…", "Claude Code knows it too", "Permissions…", "-", "Quit Clear Dive"])
        #expect(menu.menu.item(withTitle: "Model")?.badge?.stringValue == "Sonnet 5.6")
        let voice = try #require(menu.menu.item(withTitle: "Voice")?.submenu)
        #expect(titles(of: voice) == ["Listen for “Clear Dive”", "-", "Microphone", "My words…", "Check my voice…", "Keep recordings for 3 days"])
        #expect(voice.item(withTitle: "Microphone")?.submenu?.items.first?.title.hasPrefix("Automatic") == true)
        for title in ["Talk", "Dictate", "Type…", "Permissions…"] { try press(title) }
        try press("Check my voice…", in: voice)
        #expect(called == ["click", "dictate", "type", "set up", "check"])
    }

    @Test func saysWhatIsGoingOnAndStopsIt() throws {
        notch.layout = NotchLayout(screenWidth: 1512, left: 663.5, right: 663.5, inset: 32, menuBar: 33)
        notch.state = .thinking(since: Date.timeIntervalSinceReferenceDate)
        #expect(titles().starts(with: ["Thinking", "Stop", "-", "Talk"]))
        notch.state = .working("Filling it in", since: Date.timeIntervalSinceReferenceDate - 64.5)
        #expect(titles().starts(with: ["Filling it in", "Stop", "-", "Talk"]))
        #expect(menu.menu.items[0].badge?.stringValue == "1:04")
        // A click on the notch would end the work.
        #expect(menu.menu.item(withTitle: "Talk")?.action == nil)
        // It goes on being the same work while the person has the mouse, which they need for the menu.
        notch.state = .paused("Filling it in", after: 12)
        #expect(titles().starts(with: ["Filling it in", "Stop"]) && menu.menu.items[0].badge?.stringValue == "12 s")
        try press("Stop")
        #expect(called == ["click"])
        // The work is over, and the menu is still open.
        notch.state = .did("Filled in")
        try press("Stop")
        #expect(called == ["click"] && titles().first == "Talk")
    }

    @Test func remembersTheLastResults() throws {
        for (words, result) in [("one", "It is one"), ("two", "Two \"and\"\na half"), ("three", String(repeating: "long ", count: 20)), ("four", "")] {
            log.write(.saying("Counting"), for: words)
            log.write(.doing("Clicking \(words)", careful: false), for: words)
            log.write(words == "two" ? .failed(result) : .finished(result), for: words)
        }
        let all = titles(), start = try #require(all.firstIndex(of: "Today"))
        #expect(all[(start + 1)...(start + 4)] == ["Done", "long long long long long long long l…", "Two \"and\" a half", "All of today…"])
        #expect(menu.menu.item(withTitle: "Done")?.badge?.stringValue == log.today().last?.end?.time.clock)
    }
}
