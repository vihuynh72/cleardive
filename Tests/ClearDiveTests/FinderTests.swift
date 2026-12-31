import DiveCore
import Foundation
import Testing
@testable import ClearDive

/// Runs against a small program that speaks like Claude Code with tools. What it does depends on a word in the question.
@Suite(.timeLimit(.minutes(1))) final class FinderTests {
    static let script = #"""
    #!/bin/sh
    say() { printf '%s\n' "$1"; }
    result() { say '{"type":"result","is_error":false,"result":"'"$1"'"}'; }
    while read -r line; do
        say "$line" >> asked
        case $line in
        *Nothing*) result ready ;;
        *slow*) say $$ > slow; exec sleep 60 ;;
        *long*) result "$(printf 'word %.0s' $(seq 1000))" ;;
        *empty*) result ;;
        *) say '{"type":"assistant","message":{"content":[{"type":"text","text":"Let me look."},{"type":"tool_use"}]}}'
            say '{"type":"user","message":{"content":[{"type":"tool_result"}]}}'
            result '\n<<< markdown\n# Tasks\n- Sam: \"print\" it\n>>>\n' ;;
        esac
    done
    """#

    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FileManager.default.createFile(
            atPath: folder.appending(path: "claude").path, contents: Data(Self.script.utf8), attributes: [.posixPermissions: 0o755])
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func finder(limit: Duration = .seconds(20)) -> Finder {
        Finder(about: AboutMe(file: folder.appending(path: "about me.txt")), limit: limit, source: ClaudePlan(
            model: "any", system: "", rights: Finder.rights, program: { [folder] in folder.appending(path: "claude") }, folder: folder))
    }

    func text(_ name: String) -> String { (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? "" }

    @Test func isToldAboutThePersonAndGivesOnlyTheAnswer() async throws {
        try "Team: the crew\n".write(to: folder.appending(path: "about me.txt"), atomically: true, encoding: .utf8)
        #expect(try await finder().answer("the tasks") == "<<< markdown\n# Tasks\n- Sam: \"print\" it\n>>>")
        #expect(text("asked").contains(#"\n- Team: the crew\nThe question: the tasks"#))
    }

    @Test func aLongAnswerEndsAfterAWord() async throws {
        let answer = try await finder().answer("a long one")
        #expect(answer.hasPrefix("word word") && answer.hasSuffix("word …") && (3990...4002).contains(answer.count))
    }

    @Test(arguments: [("slow", "Looking that up took too long."), ("empty", "Claude came back without an answer.")])
    func saysWhatWentWrong(question: String, error: String) async throws {
        let finder = finder(limit: question == "slow" ? .milliseconds(50) : .seconds(20))
        await #expect(throws: DriverError.failed(error)) { _ = try await finder.answer(question) }
    }

    @Test func endsWhenThePersonSaysStop() async throws {
        let work = Task { [finder = finder()] in try await finder.answer("slow") }
        var process: pid_t?
        while process == nil {
            try await Task.sleep(for: .milliseconds(10))
            process = pid_t(text("slow").trimmingCharacters(in: .newlines))
        }
        work.cancel()
        await #expect(throws: CancellationError.self) { _ = try await work.value }
        for _ in 0..<300 where kill(process!, 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(kill(process!, 0) == -1)
    }

    /// Whatever is added to the list has to read, and nothing on it may be hidden by one of the words.
    @Test func canOnlyRead() {
        #expect(Set(Finder.allowed.map { $0.components(separatedBy: "__")[2].prefix { $0 != "_" } }) == ["get", "list", "read", "search"])
        #expect(!Finder.allowed.contains { tool in Finder.hidden.contains { fnmatch($0, tool, 0) == 0 } })
        #expect(zip(Finder.rights, Finder.rights.dropFirst()).contains { $0 == ("--permission-mode", "dontAsk") })
    }
}
