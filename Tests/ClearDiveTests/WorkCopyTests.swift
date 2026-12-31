import Foundation
import Testing
@testable import ClearDive

@Suite(.timeLimit(.minutes(1)), .onAScreen) final class WorkCopyTests {
    /// With what can go wrong in a path.
    private let base = FileManager.default.temporaryDirectory.appending(path: "it's a copy \(UUID())")
    private var project: URL { base.appending(path: "project") }
    private var copy: WorkCopy { WorkCopy(project: project, folder: base.appending(path: "jobs/1/copy"), branch: "clear-dive/test") }

    init() async throws {
        for (path, text) in ["a.txt": "one\n", ".gitignore": "node_modules\n.env\ndist\n", "web/b.txt": "b\n"] { try write(text, path) }
        await run("git init -q -b main && git config user.name Sam && git config user.email sam@example.com && git add . && git commit -q -m start", in: project)
        for (path, text) in ["node_modules/x/index.js": "1", "web/node_modules/y.js": "2", ".env": "KEY=1", "dist/out.js": "3", "CLAUDE.md": "Rules\n"] {
            try write(text, path)
        }
        try write("CLAUDE.md\n", ".git/info/exclude")
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func write(_ text: String, _ path: String, in folder: URL? = nil) throws {
        let file = (folder ?? project).appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    @discardableResult
    private func run(_ line: String, in folder: URL) async -> String {
        await Shell.run(line, in: folder, path: "/usr/bin:/bin", limit: .seconds(20)).output
    }

    private func has(_ path: String) -> Bool { FileManager.default.fileExists(atPath: copy.folder.appending(path: path).path) }

    @Test func takesAlongWhatTheWorkNeedsAndNoKeys() async throws {
        try write("two\n", "a.txt")
        try write("new\n", "c.txt")
        try write("KEY=2", "web/.env.local")
        let before = await run("git status --short; git log --oneline", in: project)
        try await copy.make()
        for path in ["c.txt", "node_modules/x/index.js", "web/node_modules/y.js", "CLAUDE.md"] { #expect(has(path), "\(path)") }
        for path in [".env", "dist", "web/.env.local"] { #expect(!has(path), "\(path)") }
        // What the person has not committed yet is a commit of its own there, by the same person, and nothing changes here.
        #expect(await run("cat a.txt; git remote; git branch --show-current; git log --format='%s by %an'", in: copy.folder)
            == "two\nclear-dive/test\nUnfinished changes by Sam\nstart by Sam\n")
        #expect(await run("git status --short; git log --oneline", in: project) == before)
    }

    @Test func beginsWithTheLastCommitWhenNothingIsOpen() async throws {
        await run("git stash -q -u", in: project)
        try await copy.make()
        #expect(await run("git log --format=%s", in: copy.folder) == "start\n")
    }

    @Test func bringsTheResultHomeAsABranch() async throws {
        try await copy.make()
        #expect(try await !copy.commit("Nothing"))
        try write("done\n", "a.txt", in: copy.folder)
        #expect(try await copy.commit("Say it's done"))
        try write("broken\n", "a.txt", in: copy.folder)
        try write("rest\n", "left.txt", in: copy.folder)
        try await copy.undo()
        #expect(await copy.bringHome() == .there(1))
        #expect(await run("cat a.txt; git branch --show-current; git show clear-dive/test:a.txt; git log -1 --format=%s clear-dive/test", in: project)
            == "one\nmain\ndone\nSay it's done\n")
        #expect(!has("left.txt") && has("node_modules/x/index.js"))
        // It can come home more than once.
        try write("more\n", "a.txt", in: copy.folder)
        #expect(try await copy.commit("More"))
        #expect(await copy.bringHome() == .there(2))
    }

    /// Whoever looks at the result can also go on with it.
    @Test func neverOverwritesWhatThePersonHasDoneOnTheBranch() async throws {
        try await copy.make()
        try write("done\n", "a.txt", in: copy.folder)
        #expect(try await copy.commit("Done"))
        #expect(await copy.bringHome() == .there(1))
        await run("git switch -q clear-dive/test", in: project)
        try write("more\n", "a.txt", in: copy.folder)
        // As a git leaves it that was ended in the middle.
        try write("", ".git/index.lock", in: copy.folder)
        #expect(try await copy.commit("More"))
        #expect(await copy.bringHome() == .waits)
        await run("echo mine > mine.txt && git add . && git commit -q -m Mine && git switch -q main", in: project)
        #expect(await copy.bringHome() == .parted)
        #expect(await run("git log -1 --format=%s clear-dive/test", in: project) == "Mine\n")
    }

    /// Nobody has to look for the result of the very first work on a branch.
    @Test func aNewProjectShowsTheResultAtOnce() async throws {
        let new = base.appending(path: "made/dog walker")
        let copy = WorkCopy(project: new, folder: base.appending(path: "jobs/2/copy"), branch: "clear-dive/new", isNew: true)
        try await copy.make()
        for text in ["one\n", "two\n"] {
            try write(text, "index.html", in: copy.folder)
            #expect(try await copy.commit("More"))
            _ = await copy.bringHome()
            #expect(try String(contentsOf: new.appending(path: "index.html"), encoding: .utf8) == text)
        }
        // From here on it is theirs.
        try write("mine\n", "index.html", in: new)
        try write("three\n", "index.html", in: copy.folder)
        #expect(try await copy.commit("Even more"))
        #expect(await copy.bringHome() == .there(1))
        #expect(try String(contentsOf: new.appending(path: "index.html"), encoding: .utf8) == "mine\n")
    }

    /// The session can write into the settings of its own git, but what it puts there gets no further than the session itself.
    @Test func whatIsPlantedInTheCopyStaysThere() async throws {
        try await copy.make()
        // Not in the folder for temporary files, where programs in the fence may write too.
        let trap = URL.cachesDirectory.appending(path: "clear-dive-trap-\(UUID())").path
        defer { try? FileManager.default.removeItem(atPath: trap) }
        await run("git config core.fsmonitor \"touch '\(trap)'; false\"", in: copy.folder)
        try write("#!/bin/sh\ntouch \"\(trap)\"\n", ".git/hooks/pre-commit", in: copy.folder)
        await run("chmod +x .git/hooks/pre-commit", in: copy.folder)
        try write("done\n", "a.txt", in: copy.folder)
        #expect(try await copy.commit("Done"))
        _ = await copy.bringHome()
        #expect(!FileManager.default.fileExists(atPath: trap))
    }

    @Test func saysWhatWentWrong() async throws {
        let nowhere = WorkCopy(project: base, folder: base.appending(path: "copy"), branch: "x")
        await #expect(throws: WorkCopy.Failure.self) { try await nowhere.make() }
    }
}
