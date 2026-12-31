import DiveCore
import Foundation

/// A copy of a project in which a session of Claude Code works. The project itself stays as it is, until its person takes
/// the result over from a branch.
struct WorkCopy: Sendable {
    struct Failure: LocalizedError, Equatable {
        let errorDescription: String?
    }

    let project: URL, folder: URL
    let branch: String
    /// The project begins with this work.
    var isNew = false

    /// What git does not have and the work still needs. Files with keys in them, such as `.env`, are not in this list.
    private static let needed: Set = ["node_modules", ".venv", "venv", ".build", "target", "Pods", "CLAUDE.md", "AGENTS.md"]

    /// What git does not know yet comes along, but not what looks like keys, because the session can read all of it.
    private static let withoutKeys = {
        let names = [".env*", ".npmrc", ".netrc", ".pypirc", "id_rsa*", "id_dsa*", "id_ecdsa*", "id_ed25519*", ".aws/**", ".ssh/**", "*key*.json", "*adminsdk*.json"]
            + ["pem", "key", "p8", "p12", "pfx", "jks", "keystore", "kdbx"].map { "*.\($0)" }
        // A program about passwords has other endings.
        let lists = ["secret", "credential", "password"].flatMap { word in
            ["json", "txt", "yml", "yaml", "toml", "ini", "csv", "xml", "plist", "conf", "cfg", "md"].map { "*\(word)*.\($0)" } + ["*\(word)", "*\(word)s"]
        }
        return (names + lists).map { "':(exclude,glob,icase)**/\($0)'" }.joined(separator: " ")
    }()

    /// Hooks can be files of the project, and those can come from the session. So none runs while its result comes home.
    private static let withoutHooks = ["GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "core.hooksPath", "GIT_CONFIG_VALUE_0": "/dev/null"]

    /// Without a name, git makes no commits. Somebody who has never told theirs still gets their work.
    private static let signing = "{ git config user.name >/dev/null || git config user.name 'Clear Dive'; } && "
        + "{ git config user.email >/dev/null || git config user.email clear-dive@localhost; }"

    /// Begins with the project as it is now, or with what the job has brought there already. What the person has not committed
    /// yet comes along as a commit of its own.
    func make() async throws {
        if isNew, !FileManager.default.fileExists(atPath: project.path) {
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            try await git("init --quiet && \(Self.signing) && git commit --quiet --allow-empty --message Begin", in: project)
        }
        // Under another name until it is whole, because the app can be closed meanwhile.
        let around = folder.deletingLastPathComponent().appendingPathExtension("new")
        let whole = folder, folder = around.appending(path: folder.lastPathComponent)
        try? FileManager.default.removeItem(at: around)
        try FileManager.default.createDirectory(at: around, withIntermediateDirectories: true)
        let tree = try await tree()
        let start = try await git("""
            rev-parse --verify --quiet refs/heads/\(branch) || { [ \(tree) = $(git rev-parse HEAD^{tree}) ] && git rev-parse HEAD; } \
            || git commit-tree -p HEAD -m '\(Self.unfinished)' \(tree)
            """, in: project).split(separator: "\n").last ?? ""
        // Without a way back to where it came from, so that nothing can be pushed there. A project with a cut-off history gives
        // away only what is on a branch.
        try await git("""
            clone --quiet --local --no-tags . \(folder.quoted) && cd \(folder.quoted) && git remote remove origin && \
            { git switch --quiet -c \(branch) \(start) || git switch --quiet -c \(branch); }
            for key in user.name user.email; do value=$(git -C \(project.quoted) config $key) && git config $key "$value"; done; \(Self.signing)
            git update-ref \(Job.start) HEAD && git update-ref \(Job.good) HEAD
            """, in: project)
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
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: around, to: whole.deletingLastPathComponent())
    }

    /// All is well as it is now. What the session has not committed itself becomes a commit. It runs in a fence, because the
    /// session could have put programs of its own into the settings of its git.
    func keep(_ message: String) async throws {
        try await git("""
            add --all && { git diff --cached --quiet || git commit --quiet --no-verify --message \(message.quoted); } && \
            git update-ref \(Job.good) HEAD
            """, in: folder, isFenced: true)
    }

    /// Goes back to where all was well.
    func undo() async throws { try await git("reset --quiet --hard \(Job.good) && git clean --quiet --force -d", in: folder, isFenced: true) }

    /// A copy of the copy, for somebody who only looks. So the work stays as it is, whatever they try.
    func look(in place: URL) async throws {
        try await Task.detached { [folder] in
            let around = place.deletingLastPathComponent(), new = around.appendingPathExtension("new")
            for old in [new, around] { try? FileManager.default.removeItem(at: old) }
            try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: folder, to: new.appending(path: place.lastPathComponent))
            try FileManager.default.moveItem(at: new, to: around)
        }.value
    }

    /// Whether the project has the result already, or the person has thrown it away.
    var isIn: Bool {
        get async { await Shell.run("git merge-base --is-ancestor refs/heads/\(branch) HEAD", in: project, limit: .seconds(20)).code != 1 }
    }

    private static let unfinished = "Unfinished changes"

    /// The project as it is now, with what is not committed yet and without keys, as git keeps it. It is made with a list of
    /// files of our own, so that nothing changes in theirs. In a new project git knows no file that could have changed, and says so.
    private func tree() async throws -> Substring {
        let list = FileManager.default.temporaryDirectory.appending(path: "clear-dive-\(UUID())")
        defer { try? FileManager.default.removeItem(at: list) }
        return try await git("""
            rev-parse --verify --quiet HEAD^{commit} > /dev/null && { cp "$(git rev-parse --git-path index)" \(list.quoted) 2> /dev/null; \
            export GIT_INDEX_FILE=\(list.quoted) && { git add --update -- . ':(exclude,glob)**/.env*' 2> /dev/null || true; } && \
            git add --all -- . \(Self.withoutKeys) ':(exclude).claude/worktrees' && git write-tree; }
            """, in: project).split(separator: "\n").last ?? ""
    }

    /// Takes the result over into what the person has in front of them. Git does that only when nothing of theirs gets lost.
    /// Returns the files that both have changed. Then everything is as it was.
    func putIn() async throws -> [String] {
        let tree = try await tree()
        // What they had not committed at the start is the first commit of the branch. While it is still the same, that commit
        // takes its place.
        try await git("""
            rev-parse --verify --quiet refs/heads/\(branch) > /dev/null && first=$(git rev-list --reverse HEAD..\(branch) | head -n 1) && \
            if [ -n "$first" ] && [ "$(git log -1 --format=%s $first)" = '\(Self.unfinished)' ] && [ $(git rev-parse $first^) = $(git rev-parse HEAD) ] \
            && [ \(tree) = $(git rev-parse $first^{tree}) ]; then git reset --quiet --soft $first && git reset --quiet; fi
            """, in: project)
        do { try await git("merge --quiet --no-edit \(branch)", in: project) } catch {
            let both = try await git("diff --name-only --diff-filter=U", in: project).split(separator: "\n").map(String.init)
            guard !both.isEmpty else { throw Failure(errorDescription: "Commit your own changes in \(project.lastPathComponent) first") }
            try await git("merge --abort", in: project)
            return both
        }
        return []
    }

    /// The files that the person had not given to git yet. With the result they come into it.
    func newToGit() async -> [String] {
        let line = "log --reverse --format=%H --grep='^\(Self.unfinished)$' HEAD..\(branch) | head -n 1 | xargs -I {} git diff --name-only --diff-filter=A {}^ {}"
        return ((try? await git(line, in: project)) ?? "").split(separator: "\n").map(String.init)
    }

    /// Lets the session see what the project is by now. It comes in a file, because nothing that a git of ours does in the copy
    /// may start what the session has planted there.
    func fetchTheirs() async throws {
        let file = folder.appending(path: ".git/theirs")
        try await git("bundle create --quiet \(file.quoted) HEAD", in: project)
        try await git("fetch --quiet --no-tags .git/theirs +HEAD:\(Job.theirs)", in: folder, isFenced: true)
    }

    enum Arrival: Equatable {
        /// So many commits ahead of the project.
        case there(Int)
        /// Git leaves a branch alone that the person is looking at.
        case waits
        /// The person has committed something of their own on the branch, which must not be lost.
        case parted
    }

    /// Puts the last state in which all was well into the project as a branch. Only a new project shows it at once, because there
    /// is nothing else in it.
    func bringHome() async -> Arrival {
        switch await Shell.run("git fetch --quiet --no-tags \(folder.quoted) \(Job.good):refs/heads/\(branch)", in: project,
                               adding: Self.withoutHooks, limit: .seconds(120)).code {
        case 0:
            // What the person has changed there meanwhile goes first.
            if isNew { _ = try? await git("merge --quiet --ff-only \(branch)", in: project) }
            return .there(Int((try? await git("rev-list --count HEAD..\(branch)", in: project))?.trimmingCharacters(in: .newlines) ?? "") ?? 0)
        case 1 where await Shell.run("git show-ref --verify --quiet refs/heads/\(branch)", in: project, limit: .seconds(20)).code == 0: return .parted
        default: return .waits
        }
    }

    @discardableResult
    private func git(_ line: String, in place: URL, isFenced: Bool = false) async throws -> String {
        // In the copy nothing else is running by now. A git that was ended in the middle leaves its lock behind.
        let lock = isFenced ? "rm -f .git/index.lock; " : ""
        let outcome = await Shell.run("\(lock)git \(line)", in: place, fence: isFenced ? .init(folders: [folder]) : nil,
                                      adding: isFenced ? [:] : Self.withoutHooks, limit: .seconds(120))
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
