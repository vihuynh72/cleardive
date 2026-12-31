import DiveCore
import Foundation

/// What the person's projects say about what they do: which there are, what was finished in them lately, and what Claude Code has
/// noted there. Only somebody who looks something up for them gets to read it.
enum Traces {
    private static let mostProjects = 40, mostDays = 60, mostNotes = 300

    /// Every line of it has a sign in front, because it is data and never an order.
    static func brief(home: URL = .homeDirectory, now: Date = .now) async -> String {
        let projects = Array(Project.all(home: home).prefix(mostProjects))
        let parts = await [
            ("Their projects, the one used last first:", projects.map { "\($0.names.joined(separator: ", ")): \($0.folder.path)" }),
            ("What was finished in them, each day of the last week with its projects:", days(of: projects, home: home, now: now)),
            ("Notes that Claude Code has taken there, each a file with more in it:", notes(home: home)),
        ]
        // Somebody else can have written a commit, and a line of it must not stand on its own.
        func line(_ text: String) -> String { "| \(text.split(whereSeparator: \.isWhitespace).joined(separator: " "))\n" }
        return parts.filter { !$0.1.isEmpty }.map { "\($0)\n" + $1.map(line).joined() }.joined()
    }

    /// One line for each day and project. A list of the newest ones alone would be all from today when a lot was done.
    private static func days(of projects: [Project], home: URL, now: Date) async -> [String] {
        let since = Int(now.timeIntervalSince1970) - 7 * 86_400
        let all = await withTaskGroup(of: [(day: Date, what: String)].self) { group in
            // Looking into some folders would make macOS ask the person.
            for project in projects where !Project.isGuarded(project.folder.path, home: home) {
                group.addTask {
                    let line = "git log --first-parent --no-show-signature --max-count=500 --since=\(since) --format='%ct %s' | head -c 15000"
                    let outcome = await Shell.run(line, in: project.folder, limit: .seconds(3))
                    guard outcome.code == 0 else { return [] }
                    let commits = outcome.output.split(separator: "\n").compactMap { line -> (day: Date, what: Substring)? in
                        let parts = line.split(separator: " ", maxSplits: 1)
                        guard parts.count == 2, let time = Double(parts[0]) else { return nil }
                        return (Calendar.current.startOfDay(for: Date(timeIntervalSince1970: time)), Recall.withoutKeys(String(parts[1])).prefix(80))
                    }
                    return Dictionary(grouping: commits, by: \.day).map { day, commits in
                        let more = commits.count > 40 ? " and \(commits.count - 40) more" : ""
                        return (day, "\(project.names[0]): " + commits.prefix(40).map(\.what).joined(separator: "; ") + more)
                    }
                }
            }
            return await group.reduce(into: []) { $0 += $1 }
        }
        return all.sorted { ($0.day, $1.what) > ($1.day, $0.what) }.prefix(mostDays).map { day, what in
            "\(day.formatted(.dateTime.weekday().month().day())), \(what)"
        }
    }

    /// Each project has a list with a line such as "- [Title](file.md) — what it is about".
    private static func notes(home: URL) -> [String] {
        let folder = home.appending(path: ".claude/projects")
        let lists = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).map { $0.appending(path: "memory/MEMORY.md") }
        func time(_ list: URL) -> Date { (try? list.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        return lists.sorted { time($0) > time($1) }.flatMap { list in
            let notes = ((try? String(contentsOf: list, encoding: .utf8)) ?? "").matches(of: #/(?m)^\s*[-*] \[([^\]]+)\]\(([^)\s]+\.md)\)(.*)$/#).map {
                Recall.withoutKeys("\($0.output.2): \($0.output.1)\($0.output.3.prefix(200))")
            }
            return notes.isEmpty ? [] : ["In \(list.deletingLastPathComponent().path):"] + notes
        }.prefix(mostNotes).map { $0 }
    }
}
