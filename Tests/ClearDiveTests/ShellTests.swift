import Foundation
import Testing
@testable import ClearDive

@Suite(.onAScreen) final class ShellTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "shell-\(UUID())")
    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func run(_ line: String, fence: Shell.Fence? = nil, limit: Duration = .seconds(20)) async -> Shell.Outcome {
        await Shell.run(line, in: folder, fence: fence, limit: limit)
    }

    @Test func saysHowItWentAndWhatWasPrinted() async {
        #expect(await run("pwd -P > where; echo good; echo bad >&2; exit 3") == .init(code: 3, output: "good\nbad\n", isLate: false))
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "where").path))
        #expect(await run("true").code == 0)
    }

    @Test func keepsTheEndOfALongText() async {
        let outcome = await run("yes 0123456789 | head -n 20000; echo last")
        #expect(outcome.output.count == Shell.longestOutput && outcome.output.hasSuffix("last\n"))
    }

    /// Something like a server can go on after the line that has started it.
    @Test func leavesNothingRunning() async throws {
        let start = ContinuousClock.now
        #expect(await run("(sleep 61; echo late) & echo $! > child; echo done").output == "done\n")
        // On a busy Mac the first limit can be over before the shell has come to write anything.
        for limit in [400, 4000] where !FileManager.default.fileExists(atPath: folder.appending(path: "other").path) {
            #expect(await run("(sleep 62 & echo $! > other; wait)", limit: .milliseconds(limit)).isLate)
        }
        #expect(start.duration(to: .now) < .seconds(10))
        for name in ["child", "other"] {
            let text = try String(contentsOf: folder.appending(path: name), encoding: .utf8)
            let id = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
            // macOS clears it away in its own time.
            for _ in 0..<200 where kill(id, 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(kill(id, 0) == -1, "\(name) still runs")
        }
    }

    /// A folder with one program in it can hold anything else, so only that one is opened and not the folder around it.
    @Test func knowsWhatProgramsNeed() {
        let folders = Shell.programFolders(in: "/usr/bin:/Users/sam/.tool/bin:/Users/samuel/.bun/bin", home: "/Users/sam")
        #expect(folders.contains("/Users/sam/.tool/bin") && folders.contains("/Users/sam/.nvm"))
        #expect(folders.allSatisfy { $0.hasPrefix("/Users/sam/") } && !folders.contains("/Users/sam/.tool"))
    }

    @Test func endsWhenItIsCancelled() async {
        let start = ContinuousClock.now, task = Task { await run("sleep 63") }
        try? await Task.sleep(for: .milliseconds(200))
        task.cancel()
        #expect(await task.value.code != 0)
        #expect(start.duration(to: .now) < .seconds(10))
    }

    @Test func staysInsideItsFence() async throws {
        let home = URL.homeDirectory.appending(path: "clear-dive-test-\(UUID())")
        defer { try? FileManager.default.removeItem(at: home) }
        let fence = Shell.Fence(folders: [folder])
        #expect(await run("echo x > inside && cat inside", fence: fence).output == "x\n")
        #expect(await run("echo x > '\(home.path)'", fence: fence).code != 0)
        #expect(!FileManager.default.fileExists(atPath: home.path))
        #expect(await run("ls ~", fence: fence).code != 0)
        // By number, so that no name has to be looked up.
        let away = await run("nc -z -w 2 1.1.1.1 443", fence: fence)
        #expect(away.code != 0)
        // A test may talk to a server that it has started itself.
        let own = "nc -l 127.0.0.1 48713 > /dev/null & sleep 0.3; nc -z -w 2 127.0.0.1 48713"
        #expect(await run(own, fence: fence).code == 0)
    }

    /// Whatever this app starts has the rights of this app. The kernel is only asked, and nothing of it is done.
    @Test func reachesNoOtherApp() async throws {
        let ask = """
            import ctypes, os
            is_closed = ctypes.CDLL(None).sandbox_check
            is_closed.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int]
            for what in ["appleevent-send", "lsopen", "hid-control", "device-microphone", "device-camera"]:
                print(is_closed(os.getpid(), what.encode(), 0), end=" ")
            for name in ["windowserver.active", "pasteboard.1", "audio.audiohald", "replayd", "tccd", "SecurityServer"]:
                print(is_closed(os.getpid(), b"mach-lookup", 2, ctypes.c_char_p(f"com.apple.{name}".encode())), end=" ")
            print(is_closed(os.getpid(), b"mach-lookup", 2, ctypes.c_char_p(b"org.chromium.Chromium.MachPortRendezvousServer.1")))
            """
        try ask.write(to: folder.appending(path: "ask.py"), atomically: true, encoding: .utf8)
        let fence = Shell.Fence(folders: [folder]), outcome = await run("python3 ask.py", fence: fence)
        #expect(outcome.output == String(repeating: "1 ", count: 11) + "0\n")

        // One that it has not started itself goes on. A check that installs this very app would end it otherwise.
        let other = Process()
        (other.executableURL, other.arguments) = (URL(filePath: "/bin/sleep"), ["64"])
        try other.run()
        defer { other.terminate() }
        #expect(await run("kill -9 \(other.processIdentifier)", fence: fence).code != 0 && other.isRunning)
    }
}
