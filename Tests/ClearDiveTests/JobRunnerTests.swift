import DiveCore
import Foundation
import Testing
@testable import ClearDive

/// Runs against a small program that speaks like Claude Code. What it does with each order stands in `play`, by its number.
@MainActor @Suite(.timeLimit(.minutes(1)), .onAScreen) final class JobRunnerTests {
    private static let script = #"""
    #!/bin/bash
    base=${0%/*}
    echo "$*" >> "$base/starts"
    say() { printf '%s\n' "$1"; }
    answer() { say '{"type":"result","is_error":false,"structured_output":'"$1"'}'; }
    report() { answer '{"did":"'"$1"'","state":"done","next":""}'; }
    trouble() { say '{"type":"result","is_error":true,"terminal_reason":"api_error","result":"'"$1"'"}'; }
    check() { printf '{"claim":"%s","script":"%s","kind":"%s"}' "$1" "$2" "$3"; }
    plan() { local IFS=,; answer '{"assumed":["It is for everybody"],"checks":['"$*"']}'; }
    say '{"type":"system","subtype":"init","permissionMode":"dontAsk","sandbox_enabled":true,"mcp_servers":[],"apiKeySource":"none"}'
    while read -r line; do
        case $line in
        *end_session*) exit ;;
        *interrupt*) trouble stopped; continue ;;
        esac
        n=$(($(cat "$base/n" 2>/dev/null || echo 0) + 1)); echo $n > "$base/n"
        say "$line" >> "$base/orders"
        . "$base/play"
    done
    """#

    /// The plan of most tests: two steps, and one that nobody is told about.
    private static let plan = #"plan "$(check 'The text is there' 'test -f a.txt' keep)" "$(check 'There is a gallery' 'grep -q gallery a.txt' new)" "$(check 'It has photos' 'cat photos.txt' new)" "$(check 'They open' 'test -s photos.txt' secret)""#

    private let base = FileManager.default.temporaryDirectory.appending(path: "job \(UUID())")
    private var project: URL { base.appending(path: "project") }
    private var runners: [JobRunner] = []

    init() async throws {
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Self.script.write(to: base.appending(path: "claude"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.appending(path: "claude").path)
        await run("git init -q -b main && git config user.name Sam && git config user.email sam@example.com && echo text > a.txt && git add . && git commit -q -m start")
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    @discardableResult
    private func run(_ line: String) async -> String {
        await Shell.run(line, in: project, path: "/usr/bin:/bin", limit: .seconds(20)).output
    }

    private func text(_ name: String) -> String { (try? String(contentsOf: base.appending(path: name), encoding: .utf8)) ?? "" }

    private var parts: JobRunner.Parts {
        JobRunner.Parts(program: { [base] in base.appending(path: "claude") }, path: { "/usr/bin:/bin" }, limit: .seconds(10),
                        glance: .milliseconds(20), pause: .milliseconds(50), mostTrouble: 4)
    }

    private func job(_ play: String) throws -> JobRunner {
        try "case $n in \(play)\nesac".write(to: base.appending(path: "play"), atomically: true, encoding: .utf8)
        let runner = JobRunner(Job(words: "Add a gallery"), project: project, branch: "clear-dive/gallery", in: base.appending(path: "job"), parts: parts)
        runners.append(runner)
        return runner
    }

    private func soon(_ isTrue: () -> Bool) async -> Bool {
        for _ in 0..<1500 where !isTrue() { try? await Task.sleep(for: .milliseconds(10)) }
        return isTrue()
    }

    @Test func worksUntilTheChecksPass() async throws {
        let runner = try job("""
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; report "Added a gallery" ;;
            3) report "Added photos" ;;
            4) touch photos.txt; report "Added photos" ;;
            5) echo sun.jpg > photos.txt; report "Filled it" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .done && runner.record.commits == 3 && runner.record.job.assumed == ["It is for everybody"])
        // The project itself is as it was, and the result is in a branch.
        #expect(await run("cat a.txt; ls; git show clear-dive/gallery:photos.txt; git log --format=%s main..clear-dive/gallery")
            == "text\na.txt\nsun.jpg\nFilled it\nAdded photos\nAdded a gallery\n")
        let orders = text("orders")
        #expect(orders.contains("It has photos") && !orders.contains("test -s"))
        #expect(text("starts").contains("--tools Bash,Read ") && text("starts").contains("claude-sonnet-5-6"))
    }

    /// Three times nothing, and then somebody stronger from the last good state.
    @Test func startsAfreshWithTheStrongestModel() async throws {
        let runner = try job("""
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; report "Added a gallery" ;;
            3|4|5) echo mess > mess.txt; report "All good" ;;
            6) [ -e mess.txt ] || echo moon.jpg > photos.txt; report "Took another way" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .done)
        #expect(text("starts").split(separator: "\n").count == 3 && text("starts").split(separator: "\n").last?.contains("claude-opus-5-6") == true)
    }

    @Test func goesOnAfterARestart() async throws {
        var runner: JobRunner? = try job("""
            1) \(Self.plan) ;;
            2) sleep 1; echo gallery >> a.txt; report "Added a gallery" ;;
            3) echo sun.jpg > photos.txt; report "Added photos" ;;
            """)
        runner?.start()
        #expect(await soon { runner?.record.job.orders == 1 })
        // The app quits, and the session goes on by itself.
        runner?.leave()
        runner = nil
        runners = []
        try? await Task.sleep(for: .seconds(1.3))
        let later = try #require(JobRunner(in: base.appending(path: "job"), parts: parts))
        later.start()
        #expect(await soon { later.isOver })
        #expect(later.record.job.state == .done && text("starts").split(separator: "\n").count == 2)
    }

    @Test func goesOnAfterACrashAndTrouble() async throws {
        let runner = try job("""
            1) \(Self.plan) ;;
            2) trouble "Overloaded" ;;
            3) exit 3 ;;
            4) echo gallery >> a.txt; echo sun.jpg > photos.txt; report "Added both" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .done && runner.record.job.orders == 1)
        #expect(text("starts").contains("--resume") && text("orders").contains("cut off") && text("orders").contains("Overloaded"))
    }

    @Test func givesUpWhenNothingGetsThrough() async throws {
        let runner = try job("""
            1) \(Self.plan) ;;
            *) trouble "Not signed in" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .stuck("Claude Code does not get through: Not signed in"))
    }

    /// git leaves a branch alone that the person is looking at.
    @Test func bringsTheRestHomeOnceThePersonHasLeftTheBranch() async throws {
        let runner = try job("""
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; report "Added a gallery" ;;
            3) git -C '\(project.path)' switch -q clear-dive/gallery; echo sun.jpg > photos.txt; report "Added photos" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .done && runner.record.isAway && runner.record.commits == 1)
        await run("git switch -q main")
        #expect(await soon { !runner.record.isAway })
        #expect(await run("git show clear-dive/gallery:photos.txt") == "sun.jpg\n" && runner.record.commits == 2)
        #expect(!FileManager.default.fileExists(atPath: base.appending(path: "job/work").path))
    }

    /// It costs nothing and goes on by itself when the plan starts afresh.
    @Test func restsWhileThePlanIsUsedUp() async throws {
        let end = Int(Date.now.timeIntervalSince1970) + 2
        let runner = try job("""
            1) \(Self.plan) ;;
            2) say '{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","isUsingOverage":true,"resetsAt":\(end)}}' ;;
            3) echo gallery >> a.txt; echo sun.jpg > photos.txt; report "Added both" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .done && Date.now.timeIntervalSince1970 >= Double(end))
        #expect(text("starts").contains("--resume") && runner.record.job.orders == 1)
    }

    @Test func stopsWhenThePersonSaysSo() async throws {
        let runner = try job("""
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; report "Added a gallery" ;;
            3) echo half > photos.txt ;;
            """)
        runner.start()
        #expect(await soon { runner.record.job.orders == 2 && runner.record.isWaiting })
        await runner.stop()
        #expect(runner.record.job.state == .stopped && runner.record.commits == 1)
        #expect(await run("git show clear-dive/gallery:a.txt; git show clear-dive/gallery:photos.txt 2>/dev/null") == "text\ngallery\n")
    }

    @Test func saysWhenThereIsNoWayToTell() async throws {
        let useless = #"plan "$(check 'The text is there' 'test -f a.txt' new)""#
        let runner = try job("1|2) \(useless) ;;")
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .stuck("I found no way to check when this is done.") && text("orders").contains("None of the checks"))
    }

    /// Something in Claude Code has changed, and it would work without a fence.
    @Test func doesNotWorkWithoutAFence() async throws {
        let script = Self.script.replacingOccurrences(of: #""sandbox_enabled":true"#, with: #""sandbox_enabled":false"#)
        try script.write(to: base.appending(path: "claude"), atomically: false, encoding: .utf8)
        let runner = try job("1) \(Self.plan) ;;")
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .stuck("Claude Code did not start as it should: it has no fence."))
    }
}
