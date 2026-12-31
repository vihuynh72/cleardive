import Foundation
import Testing
@testable import ClearDive

@Suite struct ProjectsTests {
    private let home = FileManager.default.temporaryDirectory.appending(path: "projects-\(UUID())")

    private func write(_ text: String, to path: String, at time: Date = .now) throws {
        let file = home.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: file.path)
    }

    /// Nothing is opened where macOS would ask first, not even to see whether it is there.
    @Test func doesNotLookWhereMacOSWouldAsk() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try write("# Secret title", to: "Documents/essay/README.md")
        // What the app has begun itself is found without Claude Code knowing it.
        try write("", to: "Clear Dive/dog-walker/.git/HEAD")
        try write("", to: "Clear Dive/quiz.html")
        let known = ["essay", "essay/.claude/worktrees/a1"].map { (home.appending(path: "Documents/\($0)").path, [String: String]()) }
        try write(String(decoding: JSONEncoder().encode(["projects": Dictionary(uniqueKeysWithValues: known)]), as: UTF8.self), to: ".claude.json")
        #expect(Set(Project.all(home: home).map(\.names)) == [["essay"], ["dog-walker"]])
    }

    @Test func findsAProjectByWhatPeopleCallIt() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        for name in ["break-reminder", "personal-website", "notes", "break-reminder/copy"] {
            try write("", to: "work/\(name)/note.txt")
        }
        for name in ["break-reminder", "personal-website"] { try write("", to: "work/\(name)/.git/HEAD") }
        try write("gitdir: elsewhere", to: "work/break-reminder/copy/.git")
        try write("```sh\n# or\n```\n# Pit Stop\n# Later", to: "work/break-reminder/README.md")
        try write("# CLAUDE.md\nRules", to: "work/break-reminder/CLAUDE.md")
        let work = home.appending(path: "work").path
        let known = Dictionary(uniqueKeysWithValues: ["break-reminder", "personal-website", "notes", "break-reminder/copy", "gone"]
            .map { ("\(work)/\($0)", [String: String]()) })
        try write(String(decoding: JSONEncoder().encode(["projects": known]), as: UTF8.self), to: ".claude.json")
        let sessions = work.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        try write("", to: ".claude/projects/\(sessions)-break-reminder/a.jsonl", at: .now.addingTimeInterval(-500))
        try write("", to: ".claude/projects/\(sessions)-personal-website/b.jsonl")

        let all = Project.all(home: home)
        #expect(all.map(\.names) == [["personal-website"], ["break-reminder", "Pit Stop"]])
        for (said, folder) in [("the personal website", "personal-website"), ("Pit Stop", "break-reminder"), ("break reminder", "break-reminder")] {
            #expect(Project.named(said, in: all)?.folder.lastPathComponent == folder, "\(said)")
        }
        #expect(Project.named("notes", in: all) == nil)
        #expect(Project.all(home: home.appending(path: "nobody")) == [])
    }
}
