import DiveCore
import Foundation

/// A folder in which this person works with Claude Code.
struct Project: Equatable, Sendable {
    let folder: URL
    /// Its folder, and the titles of its README and CLAUDE.md, because "Pit Stop" can live in "break-reminder".
    let names: [String]

    /// Those with a git history, the one that was used last first.
    static func all(home: URL = .homeDirectory) -> [Project] {
        guard let data = try? Data(contentsOf: home.appending(path: ".claude.json")),
              let known = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["projects"] as? [String: Any] else { return [] }
        // macOS asks the person before an app may look in here. That is only worth it for the project that they mean, so of the
        // others only the name of the folder is known.
        let guarded = ["Desktop", "Documents", "Downloads", "Library/CloudStorage", "Library/Mobile Documents"].map { "\(home.path)/\($0)/" }
        let isGuarded = { (path: String) in (guarded + ["/Volumes/"]).contains(where: path.hasPrefix) }
        // A worktree has a file there and not a folder. It is a copy of a project that is in the list itself.
        let folders = known.keys.filter {
            isGuarded($0) ? !$0.contains("/worktrees/") : (try? FileManager.default.contentsOfDirectory(atPath: $0 + "/.git")) != nil
        }
        return folders.map { ($0, lastUse(of: $0, home: home)) }.sorted { $0.1 > $1.1 }.map { path, _ in
            let folder = URL(filePath: path), files = isGuarded(path) ? [] : ["README.md", "CLAUDE.md"]
            return Project(folder: folder, names: [folder.lastPathComponent] + files.compactMap { title(of: folder.appending(path: $0)) })
        }
    }

    static func named(_ name: String, in all: [Project]) -> Project? {
        // Where two share a name, the last one in the list has it.
        let names = AppNames(all.reversed().flatMap { project in project.names.map { ($0, project) } })
        return names[name] ?? (name.lowercased().hasPrefix("the ") ? names[String(name.dropFirst(4))] : nil)
    }

    /// Claude Code keeps the sessions of each folder in one that is named after it, with a dash for every other sign.
    private static func lastUse(of path: String, home: URL) -> Date {
        let name = String(path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        let sessions = try? FileManager.default.contentsOfDirectory(
            at: home.appending(path: ".claude/projects/\(name)"), includingPropertiesForKeys: [.contentModificationDateKey])
        return (sessions ?? []).compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .max() ?? .distantPast
    }

    /// The first heading that is not inside a piece of code. Many files are only headed with their own name.
    private static func title(of file: URL) -> String? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        var isCode = false
        for line in text.prefix(4000).split(whereSeparator: \.isNewline) {
            if line.hasPrefix("```") { isCode.toggle() }
            guard !isCode, line.hasPrefix("# ") else { continue }
            let title = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
            return title.hasSuffix(".md") ? nil : title
        }
        return nil
    }
}
