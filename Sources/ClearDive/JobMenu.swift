import AppKit
import DiveCore

/// The lines about the work that goes on by itself or is over, each with its checks.
@MainActor
struct JobMenu {
    let jobs: Jobs

    func fill(_ menu: NSMenu) {
        if jobs.runners.isEmpty {
            text("Say “work on”, the project and your wish", in: menu)
        }
        for runner in jobs.runners.suffix(8).reversed() {
            let item = menu.addItem(withTitle: runner.name, action: nil, keyEquivalent: "")
            item.badge = NSMenuItemBadge(string: value(of: runner.record))
            item.submenu = about(runner)
        }
    }

    private func value(of record: JobRunner.Record) -> String {
        if record.pausedUntil != nil { return "paused" }
        return switch record.job.state {
        case .planning: "planning"
        case .working: "\(record.job.passing) of \(record.job.checks.count)"
        case .done: "done"
        case .stuck: "stuck"
        case .stopped: "stopped"
        }
    }

    private func about(_ runner: JobRunner) -> NSMenu {
        let menu = NSMenu(), job = runner.record.job
        // Without this, everything that cannot be clicked is grey.
        menu.autoenablesItems = false
        text("“\(job.words)”", in: menu)
        if let end = runner.record.pausedUntil { text("Paused until \(end.formatted(.dateTime.weekday().hour().minute()))", in: menu) }
        if case .stuck(let why) = job.state { text(why, in: menu) }
        if runner.record.isAway { text("You are looking at its branch. The last commits come as soon as you switch to another one.", in: menu) }
        if !runner.doing.isEmpty { text("Now: \(runner.doing)", in: menu) }
        if !job.checks.isEmpty { menu.addItem(.sectionHeader(title: "What has to be true")) }
        for check in job.checks { text(check.claim, in: menu).state = check.passes ? .on : check.isGivenUp ? .mixed : .off }
        if !job.assumed.isEmpty { menu.addItem(.sectionHeader(title: "What was assumed")) }
        for sentence in job.assumed { text(sentence, in: menu) }
        if let left = job.unchecked, !left.isEmpty { menu.addItem(.sectionHeader(title: "What nobody could check")) }
        for sentence in job.unchecked ?? [] { text(sentence, in: menu) }
        menu.addItem(.separator())
        if runner.record.commits > 0 {
            if runner.isOver, runner.record.isIn != true { menu.add("Put it in") { try? jobs.work(on: runner.name, "put it in") } }
            menu.add("Copy the name of the branch") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(runner.record.branch, forType: .string)
            }
        }
        menu.add("Show in the Finder") { NSWorkspace.shared.activateFileViewerSelecting([runner.record.project]) }
        if runner.isOver {
            menu.add("Remove from the list") { jobs.remove(runner) }
        } else {
            menu.add("Stop") { Task { await runner.stop() } }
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
}
