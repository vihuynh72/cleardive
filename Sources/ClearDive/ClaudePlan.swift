import DiveCore
import Foundation
import Synchronization

/// Claude on the person's own plan: it runs the `claude` program (Claude Code) that they have installed and signed in to.
/// Every conversation gets a process of its own, because a fresh one answers fastest, and the next one is kept ready.
final class ClaudePlan: DriverSource {
    private let program: @Sendable () -> URL?
    private let arguments: [String]
    private let folder: URL
    private let patience: Duration
    /// The process that waits for the next conversation.
    private let ready = Mutex<(process: ClaudeProcess, hello: Task<Bool, Never>)?>(nil)

    /// `system` is what the model is told before everything else. `patience` is how long a process waits for a conversation.
    init(model: String, effort: String? = nil, system: String, program: @escaping @Sendable () -> URL? = { find() },
         folder: URL = .applicationSupportDirectory.appending(path: "Clear Dive/claude"), patience: Duration = .seconds(600)) {
        self.program = program
        self.folder = folder
        self.patience = patience
        // Without tools, settings or a saved history it can only read and answer. `--bare` would not use the plan.
        arguments = ["-p", "--model", model, "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                     "--include-partial-messages", "--tools", "", "--strict-mcp-config", "--setting-sources", "",
                     "--disable-slash-commands", "--no-session-persistence", "--system-prompt", system]
            + (effort.map { ["--effort", $0] } ?? [])
    }

    func warmUp() async {
        let new = ready.withLock { waiting -> (process: ClaudeProcess, hello: Task<Bool, Never>)? in
            guard waiting?.process.isRunning != true else { return nil }
            waiting = (try? start()).map { new in
                // The first answer of a process is slow, so it is spent on nothing.
                let hello = new.look("Nothing to do yet. Answer only with the word: ready", picture: nil)
                return (new, Task { (try? await hello.reduce("", +)) != nil })
            }
            return waiting
        }
        guard let new else { return }
        let isWarm = await new.hello.value
        Task { [weak self, weak process = new.process, patience] in
            // One that failed is not kept: it would not notice that the person has signed in meanwhile.
            if isWarm { try? await Task.sleep(for: patience) }
            self?.ready.withLock { waiting in
                // Otherwise a conversation has taken it meanwhile.
                guard waiting?.process === process else { return }
                waiting?.process.end()
                waiting = nil
            }
        }
    }

    func next() async throws -> any Driver {
        defer { Task { await warmUp() } }
        let waiting = ready.withLock { waiting in
            defer { waiting = nil }
            return waiting
        }
        // A request does not wait for a greeting that is still under way.
        waiting?.hello.cancel()
        if let waiting, waiting.process.isRunning { return waiting.process }
        return try start()
    }

    private func start() throws -> ClaudeProcess {
        guard let program = program() else {
            throw DriverError.missing("Claude Code is not installed. Get it at claude.com/claude-code and sign in.")
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return try ClaudeProcess(program, arguments, in: folder)
        } catch {
            throw DriverError.failed("Claude Code could not be started. \(error.localizedDescription)")
        }
    }

    /// An app that was opened from the Finder does not know the PATH of the person's shell. So this looks where the
    /// installers put the program, and asks the shell only when it is not there.
    static func find() -> URL? {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin"]
            .map { URL(filePath: "\($0)/claude") }.first { FileManager.default.isExecutableFile(atPath: $0.path) } ?? fromShell
    }

    /// Asked only once, because a shell can take a second to start.
    private static let fromShell = find(with: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")

    static func find(with shell: String) -> URL? {
        let answer = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: answer) }
        let process = Process()
        process.executableURL = URL(filePath: shell)
        // `which` is a program of its own and knows no aliases. It answers into a file, because a pipe stays open for as
        // long as anything runs that the person's start-up files have started.
        process.arguments = ["-l", "-i", "-c", "/usr/bin/which claude > '\(answer.path)'"]
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // Those files can hang, and an interactive shell ignores a polite request to end.
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
        return (try? String(contentsOf: answer, encoding: .utf8))?.split(separator: "\n").first.map { URL(filePath: String($0)) }
    }
}
