import Foundation
import Synchronization

/// Runs a line of shell in a folder, and waits until it is over.
enum Shell {
    struct Outcome: Equatable, Sendable {
        /// 0 when all went well, as always in a shell.
        let code: Int32
        /// What it printed, with its errors. Of a long text only the end, because that says what went wrong.
        let output: String
        /// Whether it was ended because it took too long.
        let isLate: Bool
    }

    /// What a line may not do because somebody else has written it: use the network, write outside of `folders`, read what is
    /// private, or reach any other app. Whatever this app starts could click, listen and look at the screen like the app itself.
    struct Fence: Sendable {
        var folders: [URL]

        /// All that a program without a window needs from macOS. Claude Code's own fence opens the same ones, so a script that
        /// was tried in there does the same in here. Only the parts of a headless Chromium find each other here and not there.
        private static let services = [
            "FontObjectsServer", "bsd.dirhelper", "coreservices.launchservicesd", "fonts", "logd", "lsd.mapdb", "system.logger",
            "system.notification_center", "system.opendirectoryd.libinfo", "system.opendirectoryd.membership",
        ]

        /// In the language of `sandbox-exec`, where the last rule that fits counts. It wants paths without links in them.
        func rules(path: String, home: String = NSHomeDirectory()) -> String {
            func all(_ paths: [String]) -> String { paths.map { "(subpath \"\($0)\")" }.joined(separator: " ") }
            let places = folders.map { $0.path(percentEncoded: false).real }, own = all(places + ownFolders)
            // Compilers are started from the folder around it, and have to find out where they are.
            let around = places.map { "(literal \"\(URL(filePath: $0).deletingLastPathComponent().path(percentEncoded: false).real)\")" }.joined(separator: " ")
            return """
                (version 1)(allow default)(deny appleevent-send lsopen hid-control device-microphone device-camera)
                (deny signal)(allow signal (target same-sandbox))
                (deny mach-lookup)(allow mach-lookup (global-name-prefix "org.chromium.") \(Self.services.map { "(global-name \"com.apple.\($0)\")" }.joined(separator: " ")))
                (deny network*)
                (allow network-outbound (remote ip "localhost:*") (literal "/private/var/run/mDNSResponder") (remote unix-socket \(own)))
                (allow network-bind network-inbound (local ip "localhost:*"))
                (deny file-write*)(allow file-write* (subpath "/dev") \(own))
                (deny file-read* \(all([home, "/Users", "/Volumes"])))(allow file-read-metadata (vnode-type DIRECTORY))
                (allow file-read* \(all(programFolders(in: path, home: home))))
                (deny file-read* (require-all (subpath "\(home)") (regex #"/(credentials|settings[.]xml|gradle[.]properties)[^/]*$")))
                (allow file-read* \(own) \(around))
                """
        }
    }

    /// Where programs of this person keep what is temporary, and compilers what they have made before.
    static let ownFolders = [_CS_DARWIN_USER_TEMP_DIR, _CS_DARWIN_USER_CACHE_DIR].compactMap { which -> String? in
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        return confstr(which, &path, path.count) > 0 ? String(cString: path).real : nil
    }

    /// An app that was opened from the Finder does not know where the person's own programs are, so their shell is asked,
    /// once, because it can take a second to start.
    static let path = ask("echo \"$PATH\"", of: ofThisPerson)
        ?? "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    /// What programs need from the home folder: the folders of that path, and what compilers and package managers keep there.
    static func programFolders(in path: String, home: String = NSHomeDirectory()) -> [String] {
        let known = [
            ".asdf", ".bun", ".cargo", ".config/git", ".deno", ".gitconfig", ".gradle", ".local/pipx", ".local/share/mise", ".local/share/uv",
            ".m2", ".npm/_cacache", ".nvm", ".pyenv", ".rbenv", ".rustup", ".sdkman", ".swiftpm", ".volta", "go/pkg",
            "Library/Android/sdk", "Library/Caches/Cypress", "Library/Caches/ms-playwright", "Library/Caches/org.swift.swiftpm",
            "Library/Developer/Toolchains", "Library/org.swift.swiftpm", "Library/pnpm",
        ]
        return Set(path.split(separator: ":").map(String.init).filter { $0.hasPrefix(home + "/") } + known.map { "\(home)/\($0)" }).sorted()
    }

    static var ofThisPerson: String { ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh" }

    /// The first line of what a shell answers after it has read the person's start-up files. Nil when nothing comes.
    static func ask(_ line: String, of shell: String) -> String? {
        let answer = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: answer) }
        let process = Process()
        process.executableURL = URL(filePath: shell)
        // It answers into a file, because a pipe stays open for as long as anything runs that those files have started.
        process.arguments = ["-l", "-i", "-c", "\(line) > '\(answer.path)'"]
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // They can hang, and an interactive shell ignores a polite request to end.
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
        return (try? String(contentsOf: answer, encoding: .utf8))?.split(separator: "\n").first.map(String.init)
    }

    /// The variables of this app. Those of Claude Code and of the API stay out: with a key among them, the key would pay and
    /// not the plan.
    static var withoutKeys: [String: String] {
        ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("CLAUDE") && !$0.key.hasPrefix("ANTHROPIC") }
    }

    /// `CI` tells many programs that nobody is there to answer.
    static func environment(path: String = path) -> [String: String] { withoutKeys.merging(["PATH": path, "CI": "1"]) { $1 } }

    static let longestOutput = 16_000

    static func run(_ line: String, in folder: URL, fence: Fence? = nil, path: String = path, adding more: [String: String] = [:],
                    limit: Duration) async -> Outcome {
        let process = Process(), output = Pipe(), printed = Mutex(Data()), isLate = Mutex(false)
        let bash = ["/bin/bash", "-c", line], whole = fence.map { ["/usr/bin/sandbox-exec", "-p", $0.rules(path: path)] + bash } ?? bash
        process.executableURL = URL(filePath: whole[0])
        process.arguments = Array(whole.dropFirst())
        process.currentDirectoryURL = folder
        process.environment = environment(path: path).merging(more) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        // The person at the Mac comes first.
        process.qualityOfService = .utility
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return handle.readabilityHandler = nil }
            printed.withLock { $0 = Data(($0 + data).suffix(longestOutput)) }
        }
        let (running, over) = AsyncStream<Never>.makeStream()
        process.terminationHandler = { _ in over.finish() }
        do { try process.run() } catch { return Outcome(code: 127, output: error.localizedDescription, isLate: false) }
        // It leads a group of its own, so whatever it has started ends with it.
        let end = { @Sendable [group = process.processIdentifier] in _ = kill(-group, SIGKILL) }
        let watch = Task {
            // This clock stands still while the Mac sleeps.
            try await Task.sleep(for: limit, clock: .suspending)
            isLate.withLock { $0 = true }
            end()
        }
        // In a task of its own, because this one may be cancelled and still has to wait for the end.
        await withTaskCancellationHandler { await Task { for await _ in running {} }.value } onCancel: { end() }
        watch.cancel()
        // The last words may still be on their way. Something that was left running keeps the line open and must not hold this up.
        for _ in 0..<20 where output.fileHandleForReading.readabilityHandler != nil { try? await Task.sleep(for: .milliseconds(10)) }
        end()
        output.fileHandleForReading.readabilityHandler = nil
        return Outcome(code: process.terminationStatus, output: String(decoding: printed.withLock { $0 }, as: UTF8.self),
                       isLate: isLate.withLock { $0 })
    }

    /// Ends every program that was started in a folder, whoever has started it.
    static func endAll(in folder: URL) async {
        let place = folder.path(percentEncoded: false).real
        // One can start another at this very moment, so it looks again until there is none.
        for _ in 0..<100 {
            guard end(allIn: place) else { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func end(allIn place: String) -> Bool {
        var ids = [pid_t](repeating: 0, count: 8192), isAny = false
        let size = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &ids, Int32(ids.count * MemoryLayout<pid_t>.size))
        for id in ids.prefix(Int(size) / MemoryLayout<pid_t>.size) {
            var info = proc_vnodepathinfo()
            guard proc_pidinfo(id, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { continue }
            let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if path == place || path.hasPrefix(place + "/") { isAny = kill(id, SIGKILL) == 0 || isAny }
        }
        return isAny
    }
}

private extension String {
    /// `/tmp` and `/var` are links into `/private`, and Foundation leaves that out.
    var real: String {
        guard let path = realpath(self, nil) else { return self }
        defer { free(path) }
        return String(cString: path)
    }
}
