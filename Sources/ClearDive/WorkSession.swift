import DiveCore
import Foundation

/// A session of Claude Code that works in a folder by itself. Its input is a named pipe and its output a file, so it goes on
/// when this app quits, and finds its way back to it after the next start.
struct WorkSession: Sendable {
    /// Where its pipe, its output and its settings are, out of its own reach.
    let folder: URL
    /// Where it works.
    let copy: URL
    /// Claude Code knows the conversation by this.
    let id: String

    private var pipe: String { folder.appending(path: "in").path }
    private var output: URL { folder.appending(path: "out.jsonl") }

    /// Whoever holds the pipe open is the session. This needs no process number, which macOS may have given to another
    /// program meanwhile.
    var isAlive: Bool {
        let end = open(pipe, O_WRONLY | O_NONBLOCK)
        if end >= 0 { close(end) }
        return end >= 0
    }

    /// `resumes` goes on with the conversation after the session has ended. Two at a time would split it, so it only starts
    /// when none is alive.
    /// `schema` is the form of its answers.
    func start(_ program: URL, model: String, effort: String, name: String, schema: String = WorkReport.schema,
               tools: String = "Bash,Read,Edit,Write", resumes: Bool = false, path: String = Shell.path) throws {
        guard !isAlive else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appending(path: "settings.json")
        try JSONSerialization.data(withJSONObject: settings(path), options: [.prettyPrinted, .sortedKeys]).write(to: file)
        mkfifo(pipe, 0o600)
        // Open for both, so that it never sees an end of its input while this app is away.
        let input = open(pipe, O_RDWR), out = open(output.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        guard input >= 0, out >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let process = Process()
        process.executableURL = program
        process.arguments = ["-p", "--model", model, "--effort", effort, resumes ? "--resume" : "--session-id", id, "--name", name,
                             "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                             "--permission-mode", "dontAsk", "--tools", tools, "--setting-sources", "project", "--strict-mcp-config",
                             "--settings", file.path, "--json-schema", schema]
        process.currentDirectoryURL = copy
        // It waits by itself for a network that is gone. And a command that hangs ends after its time instead of going on in the
        // background, where the session would wait for it without an end.
        process.environment = Shell.environment(path: path)
            .merging(["CLAUDE_CODE_RETRY_WATCHDOG": "1", "CLAUDE_CODE_DISABLE_BACKGROUND_TASKS": "1"]) { $1 }
        process.qualityOfService = .utility
        process.standardInput = FileHandle(fileDescriptor: input, closeOnDealloc: true)
        process.standardOutput = FileHandle(fileDescriptor: out, closeOnDealloc: true)
        process.standardError = FileHandle.nullDevice
        // Without a handler, Foundation keeps the process and its open files for as long as the app runs.
        process.terminationHandler = { _ in }
        try process.run()
    }

    /// False when the session has ended.
    @discardableResult
    func order(_ words: String) -> Bool { send(["type": "user", "message": ["role": "user", "content": words]]) }

    /// Ends the order that is going on, and the session waits for the next one.
    func interrupt() { send(["type": "control_request", "request_id": UUID().uuidString, "request": ["subtype": "interrupt"]]) }

    /// It saves the conversation first.
    func end() { send(["type": "control_request", "request_id": UUID().uuidString, "request": ["subtype": "end_session"]]) }

    @discardableResult
    private func send(_ line: [String: Any]) -> Bool {
        let end = open(pipe, O_WRONLY | O_NONBLOCK)
        guard end >= 0, let data = try? JSONSerialization.data(withJSONObject: line) else { return false }
        // One that ends at this very moment must not take the app with it.
        _ = fcntl(end, F_SETNOSIGPIPE, 1)
        // A long order does not fit into the pipe at once, so from here on it may wait.
        _ = fcntl(end, F_SETFL, 0)
        return (try? FileHandle(fileDescriptor: end, closeOnDealloc: true).write(contentsOf: data + Data("\n".utf8))) != nil
    }

    /// What it has written since `place`, which moves on. A line that is not complete yet waits for the next time.
    func read(from place: inout UInt64) -> [WorkLine] {
        guard let file = try? FileHandle(forReadingFrom: output), (try? file.seek(toOffset: place)) != nil,
              let data = try? file.readToEnd(), let end = data.lastIndex(of: 10) else { return [] }
        place += UInt64(end - data.startIndex + 1)
        return data[...end].split(separator: 10).compactMap { WorkLine($0) }
    }

    /// It may do what it likes in its copy and nothing anywhere else: no other files, no network, no other apps. macOS holds
    /// that fence, and what is inside it runs without a question that nobody would answer.
    private func settings(_ path: String) -> [String: Any] {
        // Compilers are started from the folder around it, and have to find out where they are.
        let read = Shell.programFolders(in: path) + [copy.deletingLastPathComponent().path(percentEncoded: false)]
        return [
            "permissions": ["allow": ["Bash", "Edit", "Write"], "blockReadsOutsideWorkingDirectories": true,
                            "blockWritesOutsideWorkingDirectories": true],
            "sandbox": ["enabled": true, "failIfUnavailable": true, "allowUnsandboxedCommands": false, "autoAllowBashIfSandboxed": true,
                        "network": ["strictAllowlist": true, "allowLocalBinding": true],
                        "filesystem": ["allowWrite": Shell.ownFolders, "allowRead": read]],
            // Claude Code runs the hooks of a project outside of the fence.
            "disableAllHooks": true,
            // Those are rules and memories for the person's own sessions.
            "claudeMdExcludes": ["\(NSHomeDirectory())/.claude/**"], "autoMemoryEnabled": false, "includeCoAuthoredBy": false,
        ]
    }
}
