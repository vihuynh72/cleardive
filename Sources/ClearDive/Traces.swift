import DiveCore
import Foundation

/// What the person's projects say about what they do: which there are, what was finished in them on each day, and what Claude Code
/// has noted there.
enum Traces {
    /// What was finished in one project on one day, the last thing first.
    struct Day: Equatable, Sendable {
        let day: Date, project: String, what: [String]

        func line(most: Int) -> String {
            let more = what.count > most ? " and \(what.count - most) more" : ""
            return "\(day.formatted(.dateTime.weekday().month().day())), \(project): \(what.prefix(most).joined(separator: "; "))\(more)"
        }
    }

    private static let mostProjects = 40, mostDays = 60, mostNotes = 300

    /// Only somebody who looks something up for the person gets to read all of it. Every line has a sign in front, because it is data
    /// and never an order.
    static func brief(home: URL = .homeDirectory, now: Date = .now) async -> String {
        let projects = Array(Project.all(home: home).prefix(mostProjects))
        let parts = await [
            ("Their projects, the one used last first:", projects.map { "\($0.names.joined(separator: ", ")): \($0.folder.path)" }),
            ("What was finished in them, each day of the last week with its projects:", days(of: projects, home: home, now: now, limit: .seconds(3)).days.map { $0.line(most: 40) }),
            ("Notes that Claude Code has taken there, each a file with more in it:", notes(home: home)),
        ]
        // Somebody else can have written a commit, and a line of it must not stand on its own.
        func line(_ text: String) -> String { "| \(text.split(whereSeparator: \.isWhitespace).joined(separator: " "))\n" }
        return parts.filter { !$0.1.isEmpty }.map { "\($0)\n" + $1.map(line).joined() }.joined()
    }

    /// One for each day and project. A list of the newest things alone would be all from today when a lot was done. `isAll` is
    /// whether every project has said something, so that a day without anything really had nothing.
    static func days(of projects: [Project]? = nil, home: URL = .homeDirectory, now: Date = .now, limit: Duration = .seconds(15)) async -> (days: [Day], isAll: Bool) {
        let projects = projects ?? Array(Project.all(home: home).prefix(mostProjects)), since = Int(now.timeIntervalSince1970) - 7 * 86_400
        // Looking into some folders would make macOS ask the person.
        let open = projects.filter { !Project.isGuarded($0.folder.path, home: home) }
        let all = await withTaskGroup(of: [Day]?.self) { group in
            for project in open {
                group.addTask {
                    // In a new one there is no commit yet, and that is no failure.
                    let line = "git rev-parse --git-dir > /dev/null && { git rev-parse -q --verify HEAD > /dev/null || exit 0; "
                        + "git log --first-parent --no-show-signature --max-count=500 --since=\(since) --format='%ct %s' | head -c 15000; }"
                    // It takes a twentieth of a second, but not while the Mac is busy.
                    let outcome = await Shell.run(line, in: project.folder, limit: limit)
                    guard outcome.code == 0 else { return nil }
                    let commits = outcome.output.split(separator: "\n").compactMap { line -> (day: Date, what: String)? in
                        let parts = line.split(separator: " ", maxSplits: 1)
                        guard parts.count == 2, let time = Double(parts[0]) else { return nil }
                        return (Calendar.current.startOfDay(for: Date(timeIntervalSince1970: time)), String(Recall.withoutKeys(String(parts[1])).prefix(80)))
                    }
                    return Dictionary(grouping: commits, by: \.day).map { Day(day: $0, project: project.names[0], what: $1.map(\.what)) }
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        let days = all.compactMap(\.self).joined().sorted { ($0.day, $1.project) > ($1.day, $0.project) }.prefix(mostDays)
        return (Array(days), open.count == projects.count && !all.contains(nil))
    }

    /// The days that a question is about, as in "what did I finish yesterday?". Nil when it is about something else, or about what is
    /// still to be done.
    static func span(of question: String, now: Date = .now) -> Range<Date>? {
        let said = question.lowercased(), calendar = Calendar.current, today = calendar.startOfDay(for: now)
        guard said.contains(#/\b(?:did|done|finish\w*|work(?:ed|ing)|shipp?\w*|commit\w*|accomplish\w*|achiev\w*|progress|built|build)\b/#), said.contains(#/\b(?:i|we|my|our)\b/#),
              !said.contains(#/\b(?:have to|need to|should|going to|will|due|calendar|meetings?)\b/#) else { return nil }
        func day(_ ago: Int) -> Date { calendar.date(byAdding: .day, value: -ago, to: today)! }
        if said.contains("yesterday") { return day(1)..<today }
        if said.contains(#/\b(?:today|this morning|so far)\b/#) { return today..<day(-1) }
        if said.contains(#/\b(?:this|last|past) (?:week|few days|seven days|7 days)\b/#) { return day(6)..<day(-1) }
        let names = calendar.weekdaySymbols.map { $0.lowercased() }
        return (1...7).first { said.contains(names[calendar.component(.weekday, from: day($0)) - 1]) }.map { day($0)..<day($0 - 1) }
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
