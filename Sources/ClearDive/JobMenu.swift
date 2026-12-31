import AppKit
import DiveCore

/// The "Jobs" submenu: each piece of work that goes on by itself or is over, with its checks.
@MainActor
final class JobMenu: NSObject, NSMenuDelegate {
    let item = NSMenuItem(title: "Jobs", action: nil, keyEquivalent: "")
    private let jobs: Jobs

    init(jobs: Jobs) {
        self.jobs = jobs
        super.init()
        item.submenu = NSMenu()
        item.submenu?.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if jobs.runners.isEmpty {
            text("Say: work on, the name of a project, and what you want", in: menu)
        }
        for runner in jobs.runners.suffix(8).reversed() {
            let item = menu.addItem(withTitle: runner.news, action: nil, keyEquivalent: "")
            item.submenu = about(runner)
        }
    }

    private func about(_ runner: JobRunner) -> NSMenu {
        let menu = NSMenu(), job = runner.record.job
        // Without this, everything that cannot be clicked is grey.
        menu.autoenablesItems = false
        text("“\(job.words)”", in: menu)
        if case .stuck(let why) = job.state { text(why, in: menu) }
        if runner.record.isAway { text("You are looking at its branch. The last commits come as soon as you switch to another one.", in: menu) }
        if !runner.doing.isEmpty { text("Now: \(runner.doing)", in: menu) }
        if !job.checks.isEmpty { menu.addItem(.sectionHeader(title: "What has to be true")) }
        for check in job.checks { text(check.claim, in: menu).state = check.passes ? .on : check.isGivenUp ? .mixed : .off }
        if !job.assumed.isEmpty { menu.addItem(.sectionHeader(title: "What I assumed")) }
        for sentence in job.assumed { text(sentence, in: menu) }
        menu.addItem(.separator())
        if runner.record.commits > 0 {
            add("Copy the name of the branch", to: menu) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(runner.record.branch, forType: .string)
            }
        }
        if runner.isOver {
            add("Remove from the list", to: menu) { [jobs] in jobs.remove(runner) }
        } else {
            add("Stop", to: menu) { Task { await runner.stop() } }
        }
        return menu
    }

    @discardableResult
    private func text(_ words: String, in menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        // A menu grows as wide as its longest line.
        item.attributedTitle = NSAttributedString(string: Self.broken(words), attributes: [.font: NSFont.menuFont(ofSize: 0)])
        return item
    }

    private static func broken(_ words: String) -> String {
        var lines = [""]
        for word in words.split(whereSeparator: \.isWhitespace) {
            if lines.last!.count + word.count > 60 { lines.append("") }
            lines[lines.count - 1] += (lines.last!.isEmpty ? "" : " ") + word
        }
        return lines.count > 6 ? lines.prefix(6).joined(separator: "\n") + "…" : lines.joined(separator: "\n")
    }

    private func add(_ title: String, to menu: NSMenu, _ act: @escaping @MainActor () -> Void) {
        let item = menu.addItem(withTitle: title, action: #selector(run), keyEquivalent: "")
        (item.target, item.representedObject) = (self, act)
    }

    @objc private func run(_ item: NSMenuItem) { (item.representedObject as? @MainActor () -> Void)?() }
}
