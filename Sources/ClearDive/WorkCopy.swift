import Foundation

/// A copy of a project in which a session of Claude Code works. The project itself stays as it is, until its person takes
/// the result over from a branch.
struct WorkCopy: Sendable {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    let project: URL, folder: URL
    let branch: String

    /// What git does not have and the work still needs. Files with keys in them, such as `.env`, are not in this list.
    private static let needed: Set = ["node_modules", ".venv", "venv", ".build", "target", "Pods", "CLAUDE.md", "AGENTS.md"]

    /// Begins with the last commit. Returns how many files the person has changed since, which stay out.
    func make() async throws -> Int {
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Without a way back to where it came from, so that nothing can be pushed there.
        try await git("clone --quiet --local --no-tags . \(folder.quoted) && cd \(folder.quoted) && git remote remove origin && git switch --quiet -c \(branch)", in: project)
        // What the person keeps out of git without saying so in the project must not come back in a commit.
        let own = try await git("rev-parse --path-format=absolute --git-path info/exclude", in: project).trimmingCharacters(in: .newlines)
        if let list = try? Data(contentsOf: URL(filePath: own)) { try list.write(to: folder.appending(path: ".git/info/exclude")) }
        let ignored = try await git("ls-files --others --ignored --exclude-standard --directory -z", in: project)
        for path in ignored.split(separator: "\0") where Self.needed.contains(path.split(separator: "/").last.map(String.init) ?? "") {
            // A clone of the file system: at once, and without taking up space a second time.
            let name = path.hasSuffix("/") ? path.dropLast() : path, to = folder.appending(path: name)
            try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: project.appending(path: name), to: to)
        }
        return try await git("status --porcelain", in: project).split(separator: "\n").count
    }

    /// Saves what the work has come to. False when nothing has changed. It runs in a fence, because the session could have
    /// put programs of its own into the settings of its git.
    func commit(_ message: String) async throws -> Bool {
        guard try await !git("status --porcelain", in: folder, isFenced: true).isEmpty else { return false }
        _ = try await git("add --all && git commit --quiet --no-verify --message \(message.quoted)", in: folder, isFenced: true)
        return true
    }

    /// Goes back to the last commit.
    func undo() async throws { _ = try await git("reset --quiet --hard && git clean --quiet --force -d", in: folder, isFenced: true) }

    /// Puts the branch into the project, where nothing else changes. Returns how many commits it is ahead.
    func bringHome() async throws -> Int {
        try await git("fetch --quiet --no-tags \(folder.quoted) +\(branch):\(branch)", in: project)
        return try await Int(git("rev-list --count HEAD..\(branch)", in: project).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    @discardableResult
    private func git(_ line: String, in place: URL, isFenced: Bool = false) async throws -> String {
        let outcome = await Shell.run("git \(line)", in: place, fence: isFenced ? .init(folders: [folder]) : nil, limit: .seconds(120))
        guard outcome.code == 0 else {
            throw Failure(errorDescription: "git: \(outcome.output.split(separator: "\n").last ?? "It took too long.")")
        }
        return outcome.output
    }
}

private extension URL {
    var quoted: String { path(percentEncoded: false).quoted }
}

private extension String {
    /// As one word for a shell, whatever is in it.
    var quoted: String { "'\(replacingOccurrences(of: "'", with: #"'\''"#))'" }
}
