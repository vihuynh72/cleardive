import DiveCore
import Foundation
import Testing
@testable import ClearDive

/// Runs against a small program that speaks like Claude Code, and does nothing but answer.
@Suite(.timeLimit(.minutes(1))) final class WorkSessionTests {
    static let script = #"""
    #!/bin/sh
    printf '%s\n' "$@" > arguments
    pwd -P >> arguments
    env | grep -E '^(CLAUDE|ANTHROPIC|CI)' | sort > variables
    say() { printf '%s\n' "$1"; }
    say '{"type":"system","subtype":"init","permissionMode":"dontAsk","sandbox_enabled":true,"mcp_servers":[],"apiKeySource":"none"}'
    report() { say '{"type":"result","is_error":false,"structured_output":{"did":"'"$1"'","state":"done","next":""}}'; }
    while read -r line; do
        case $line in
        *end_session*) exit ;;
        *interrupt*) say '{"type":"result","is_error":true,"terminal_reason":"aborted_tools"}' ;;
        *slow*) ;;
        *half*) printf '{"type":"result","is_error":false,"struct'; sleep 0.3; say 'ured_output":{"did":"half","state":"more","next":"x"}}' ;;
        *) report "${#line} letters" ;;
        esac
    done
    """#

    private let session: WorkSession, program: URL
    private var place: UInt64 = 0

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "session-\(UUID())")
        session = WorkSession(folder: folder.appending(path: "job"), copy: folder.appending(path: "copy"), id: "0e0abe64")
        program = folder.appending(path: "claude")
        try FileManager.default.createDirectory(at: session.copy, withIntermediateDirectories: true)
        try Self.script.write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    }

    deinit {
        session.end()
        try? FileManager.default.removeItem(at: session.copy.deletingLastPathComponent())
    }

    private func start(resumes: Bool = false) throws {
        try session.start(program, model: "opus", effort: "high", name: "Clear Dive: test", resumes: resumes, path: "/usr/bin:/bin")
    }

    /// Everything until an order is over.
    private func answer() async -> [WorkLine] {
        var lines: [WorkLine] = []
        for _ in 0..<600 {
            lines += session.read(from: &place)
            if case .ended = lines.last { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return lines
    }

    private func report(_ lines: [WorkLine]) -> WorkReport? {
        if case .ended(let answer) = lines.last { answer.read(WorkReport.self) } else { nil }
    }

    private func text(_ name: String) throws -> [String] {
        try String(contentsOf: session.copy.appending(path: name), encoding: .utf8).split(separator: "\n").map(String.init)
    }

    @Test func takesOneOrderAfterTheOther() async throws {
        #expect(!session.isAlive && !session.order("too early"))
        try start()
        #expect(session.order("go"))
        let first = await answer()
        #expect(first.first == .began(wrong: nil) && first.count == 2)
        // Far more than fits into the pipe at once.
        #expect(session.order(String(repeating: "long ", count: 60_000)))
        #expect(report(await answer())?.did.hasPrefix("3000") == true)
        session.order("half")
        #expect(report(await answer()) == WorkReport(did: "half", next: "x", state: .more))

        let arguments = try text("arguments")
        #expect(arguments.contains("--session-id") && arguments.contains("0e0abe64") && arguments.contains("dontAsk"))
        #expect(arguments.last?.hasSuffix("/copy") == true)
        // With a key among them, the key would pay.
        #expect(try text("variables") == ["CI=1", "CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=1", "CLAUDE_CODE_RETRY_WATCHDOG=1"])
        // Those of the project would run outside of the fence.
        #expect(try String(contentsOf: session.folder.appending(path: "settings.json"), encoding: .utf8).contains(#""disableAllHooks" : true"#))
    }

    @Test func stopsAnOrderAndEnds() async throws {
        try start()
        session.order("slow")
        try? await Task.sleep(for: .milliseconds(100))
        session.interrupt()
        #expect(await answer().last == .ended(WorkAnswer(trouble: "aborted tools")))
        session.end()
        for _ in 0..<300 where session.isAlive { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(!session.isAlive && !session.order("too late"))

        try start(resumes: true)
        session.order("again")
        #expect(await answer().first == .began(wrong: nil))
        #expect(try text("arguments").contains("--resume"))
    }

    /// The app can quit meanwhile. All that it has to know afterwards is how far it has read.
    @Test func isFoundAgain() async throws {
        try start()
        session.order("one")
        _ = await answer()
        let later = WorkSession(folder: session.folder, copy: session.copy, id: session.id)
        #expect(later.isAlive)
        // It does not start a second one beside the first.
        try later.start(program, model: "opus", effort: "high", name: "x", path: "/usr/bin:/bin")
        #expect(later.order("two"))
        #expect(await answer().count == 1)
    }
}
