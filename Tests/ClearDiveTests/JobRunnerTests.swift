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
    [ -e "$base/broken" ] && exit 1
    # A conversation that exists cannot be begun again, and one that does not exist cannot go on.
    id=$(echo "$*" | sed -E 's/.*(--session-id|--resume) ([^ ]+).*/\2/')
    case "$*" in
        *--session-id*) [ ! -e "$base/known-$id" ] || exit 1 ;;
        *) [ -e "$base/known-$id" ] || exit 1 ;;
    esac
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
        # Most tests are not about somebody who looks for what is missing. They find nothing.
        *"which proves little"*) [ -e "$base/look" ] || { plan; continue; } ;;
        esac
        touch "$base/known-$id"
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
                        glance: .milliseconds(20), pause: .milliseconds(50), mostTrouble: 4, battery: { nil }, look: 0.1,
                        about: { ["Likes short words"] }, log: WorkLog(folder: base.appending(path: "log")))
    }

    /// Each of them stands for a conversation.
    private var sessions: [String] {
        text("starts").split(separator: "\n").filter { $0.contains("--session-id") }.map(String.init)
    }

    private func job(_ play: String, parts: JobRunner.Parts? = nil) throws -> JobRunner {
        try "case $n in \(play)\nesac".write(to: base.appending(path: "play"), atomically: true, encoding: .utf8)
        let runner = JobRunner(Job(words: "Add a gallery"), project: project, branch: "clear-dive/gallery", in: base.appending(path: "job"), parts: parts ?? self.parts)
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
        #expect(sessions.map { $0.contains("claude-opus-5-6") } == [true, false, true, true])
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
        #expect(later.record.job.state == .done && sessions.count == 3)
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
        #expect(runner.record.job.state == .stuck("I found no way to check when this is done.") && text("orders").contains("passes already"))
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

    /// On a busy Mac an old test can run into its own time limit.
    @Test func aTestThatFailsByAccidentCostsNothing() async throws {
        let runs = FileManager.default.temporaryDirectory.appending(path: "runs-\(UUID())")
        defer { try? FileManager.default.removeItem(at: runs) }
        let odd = "n=$(cat \(runs.path) 2>/dev/null || echo 0); echo $((n + 1)) > \(runs.path); [ $((n % 2)) = 0 ]"
        let runner = try job("""
            1) plan "$(check 'The tests pass' '\(odd)' keep)" "$(check 'There is a gallery' 'grep -q gallery a.txt' new)" ;;
            2) echo gallery >> a.txt; report "Added a gallery" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .done && runner.record.job.orders == 1 && runner.record.job.checks.count == 2)
    }

    /// An update can take an option away, and then it ends without a word.
    @Test func doesNotStartItWithoutAnEndWhenItEndsAtOnce() async throws {
        let runner = try job("1) \(Self.plan) ;; 2) touch \"$base/broken\"; exit 1 ;;")
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .stuck("Claude Code does not get through: it ends at once"))
        // One for the plan, and four tries. After three of them it is a new conversation.
        #expect(text("starts").split(separator: "\n").count == 5 && sessions.count == 3)
    }

    /// It would answer the checks with old code, or hold the port that they need.
    @Test func leavesNoServerBehind() async throws {
        let runner = try job("""
            1) plan "$(check 'Nothing is left' '! kill -0 $(cat server || echo none) 2>/dev/null' keep)" "$(check 'There is a gallery' 'grep -q gallery a.txt' new)" ;;
            2) sleep 60 & echo $! > server; echo gallery >> a.txt; report "Added a gallery" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        let server = await run("git show clear-dive/gallery:server")
        #expect(runner.record.job.state == .done && kill(pid_t(server.trimmingCharacters(in: .newlines)) ?? 0, 0) == -1)
    }

    /// The order names what is wrong. It must reach the session, also when that was gone.
    @Test func givesTheSameOrderAgainAfterACrash() async throws {
        let runner = try job("""
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; report "Added a gallery" ;;
            3) exit 1 ;;
            4) say "$line" > "$base/fourth"; echo sun.jpg > photos.txt; report "Added photos" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .done && text("fourth").contains("cut off") && text("fourth").contains("2 of 4 checks pass now"))
    }

    /// And goes on by itself as soon as there is enough of it.
    @Test func waitsForSpaceAndPower() async throws {
        let free = base.appending(path: "free").path, charger = base.appending(path: "charger").path
        var few = parts
        (few.leastSpace, few.space) = (5, { _ in FileManager.default.fileExists(atPath: free) ? 5 : 4 })
        few.battery = { FileManager.default.fileExists(atPath: charger) ? nil : 0.19 }
        let runner = try job("""
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; echo sun.jpg > photos.txt; report "Added both" ;;
            """, parts: few)
        runner.start()
        #expect(await soon { runner.news == "project waits for space on this Mac" })
        FileManager.default.createFile(atPath: free, contents: nil)
        #expect(await soon { runner.news == "project waits for power, so plug the Mac in" })
        FileManager.default.createFile(atPath: charger, contents: nil)
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .done)
    }

    /// The person has gone on with the branch, and the job goes on too.
    @Test func putsItsWorkBesideThatOfThePerson() async throws {
        let runner = try job("""
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; report "Added a gallery" ;;
            3) (cd '\(project.path)' && git switch -q clear-dive/gallery && git commit -q --allow-empty -m Mine && git switch -q main)
               echo sun.jpg > photos.txt; report "Added photos" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .done && !runner.record.isAway && runner.record.branch == "clear-dive/gallery-2")
        #expect(await run("git log -1 --format=%s clear-dive/gallery; git log --format=%s main..clear-dive/gallery-2") == "Mine\nAdded photos\nAdded a gallery\n")
    }

    /// The app is updated while a job goes on. What a newer one writes down besides must not be missed.
    @Test func readsAJobOfAnOlderApp() throws {
        let runner = try job("")
        var record = try JSONSerialization.jsonObject(with: JSONEncoder().encode(runner.record)) as! [String: Any]
        (record["leftOut"], record["isNew"]) = (2, nil)
        #expect(Set(record.keys) == ["job", "project", "branch", "session", "place", "isWaiting", "isStrong", "commits", "isAway", "began", "leftOut"])
        try JSONSerialization.data(withJSONObject: record).write(to: base.appending(path: "job/job.json"))
        #expect(JobRunner(in: base.appending(path: "job"), parts: parts)?.record.job == runner.record.job)
    }

    /// Whatever runs then ends with the app, and that must not count against the job.
    @Test func quittingInTheMiddleIsNoFailure() async throws {
        let play = """
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; echo sun.jpg > photos.txt; report "Added both" ;;
            """
        var runner: JobRunner? = try job(play)
        runner?.onChange = { [weak runner] in if runner?.doing == "Copying the project" { runner?.leave() } }
        runner?.start()
        try? await Task.sleep(for: .milliseconds(700))
        #expect(runner?.isOver == false && !FileManager.default.fileExists(atPath: base.appending(path: "job/work").path))
        runner = nil
        runners = []
        let later = try #require(JobRunner(in: base.appending(path: "job"), parts: parts)), second = try #require(JobRunner(in: base.appending(path: "job"), parts: parts))
        later.start()
        // Another copy of the app waits until the first one is through, and then goes on from there.
        second.start()
        #expect(await soon { later.isOver && second.isOver })
        #expect(second.record.job.state == .done && sessions.count == 3)
    }

    /// All checks pass, and still something is missing. Whoever finds it only looks, whatever they try out.
    @Test func goesOnWithWhatSomebodyElseFinds() async throws {
        FileManager.default.createFile(atPath: base.appending(path: "look").path, contents: nil)
        let runner = try job("""
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; echo sun.jpg > photos.txt; git add . && git commit -q -m "Gallery and photos"; report "Added both" ;;
            3) echo mess > a.txt; rm photos.txt; plan "$(check 'Empty albums too' 'test -e empty.txt' new)" "$(check 'It is there already' 'test -s photos.txt' new)" ;;
            4) touch empty.txt; report "Added empty albums" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .done && runner.record.job.checks.map(\.claim).suffix(1) == ["Empty albums too"] && runner.record.job.checks.count == 5)
        #expect(sessions.map { $0.contains("claude-opus-5-6") } == [true, false, true, false])
        #expect(await run("git log --format=%s main..clear-dive/gallery; git show clear-dive/gallery:a.txt") == "Added empty albums\nGallery and photos\ntext\ngallery\n")
    }

    /// The tests of a project can need something that is not there behind the fence. Nobody may take that for a success.
    @Test func saysWhatItCouldNotCheck() async throws {
        let odd = #"plan "$(check 'The tests pass' 'echo no window; exit 1' keep)" "$(check 'There is a gallery' 'grep -q gallery a.txt' new)""#
        let runner = try job("""
            1) \(odd) ;;
            2) say "$line" > "$base/second"; \(odd) ;;
            3) echo gallery >> a.txt; report "Added a gallery" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(text("second").contains("no window") && runner.news == "project is done, 1 of 1. Not checked: The tests pass")
    }

    /// Nothing that the session does would make it pass.
    @Test func correctsACheckThatIsWrong() async throws {
        let runner = try job("""
            1) plan "$(check 'There is a gallery' 'grep -q gallery a.txt' new)" "$(check 'It has photos' 'test -s fotos.txt' new)" ;;
            2) echo gallery >> a.txt; echo sun.jpg > photos.txt; report "Added both" ;;
            3) answer '{"did":"Nothing","state":"stuck","next":"Check 2 looks for fotos.txt"}' ;;
            4) answer '{"assumed":[],"drop":[2],"checks":['"$(check 'It has photos' 'test -s photos.txt' new)"']}' ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .done && runner.record.job.passing == 2 && text("orders").contains("Check 2 looks for fotos.txt"))
    }

    /// What was begun is still there, and somebody new goes on with it.
    @Test func goesOnAfterAStop() async throws {
        let runner = try job("""
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; echo half > half.txt; touch "$base/half" ;;
            3) cat half.txt > "$base/seen"; echo sun.jpg > photos.txt; report "Finished it" ;;
            """)
        runner.start()
        #expect(await soon { FileManager.default.fileExists(atPath: base.appending(path: "half").path) })
        await runner.stop()
        #expect(runner.record.job.state == .stopped)
        await runner.hear(nil)
        #expect(await soon { runner.isOver })
        #expect(runner.record.job.state == .done && text("seen") == "half\n" && text("orders").contains("Others have worked on it"))
    }

    /// The result is still a branch by itself when the next wish comes, so that goes on top of it.
    @Test func goesOnFromItsOwnResult() async throws {
        let runner = try job("""
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; echo sun.jpg > photos.txt; report "Added both" ;;
            3) plan "$(check 'It is blue' 'grep -q blue a.txt' new)" ;;
            4) echo blue >> a.txt; report "Made it blue" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(await !runner.isIn && !FileManager.default.fileExists(atPath: base.appending(path: "job/work").path))
        await runner.hear("Make it blue")
        #expect(await soon { runner.isOver && runner.record.job.checks.count == 5 })
        #expect(await run("git log --format=%s main..clear-dive/gallery; git show clear-dive/gallery:a.txt") == "Made it blue\nAdded both\ntext\ngallery\nblue\n")
        await run("git merge -q clear-dive/gallery")
        #expect(await runner.isIn)
    }

    /// Both have changed the same line. The job brings that together, and its checks still have to hold.
    @Test func fitsItselfToWhatThePersonHasDone() async throws {
        let runner = try job("""
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; echo sun.jpg > photos.txt; report "Added both" ;;
            3) git merge -q refs/clear-dive/theirs; printf 'text\\ngallery\\nmine\\n' > a.txt; git commit -q -a -m "Merge yours"; report "Merged" ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        await run("echo mine >> a.txt && git commit -q -a -m Mine")
        await runner.putIn()
        #expect(runner.record.wantsIn == true && !runner.isOver)
        #expect(await soon { runner.isOver })
        #expect(text("orders").contains("Both have changed: a.txt") && runner.record.job.state == .done)
        // Without that a model would take "I like it, take it" for more work.
        #expect(runner.brief.hasSuffix("work project: put it in"))
        await runner.putIn()
        #expect(runner.record.isIn == true && runner.news == "project has it now. Nothing was pushed" && !runner.brief.contains("put it in"))
        #expect(await run("cat a.txt photos.txt; git status --short") == "text\ngallery\nmine\nsun.jpg\n")
    }

    /// Only from what has gone wrong first and then right, and it goes to whoever works there the next time.
    @Test func learnsFromWhatWentWrong() async throws {
        let runner = try job("""
            1) \(Self.plan) ;;
            2) echo gallery >> a.txt; answer '{"did":"Added a gallery","state":"done","next":"","lesson":"Do not believe this one"}' ;;
            3) report "Forgot the photos" ;;
            4) echo sun.jpg > photos.txt; answer '{"did":"Added photos","state":"done","next":"","lesson":"Do not look for photos in the web folder, it is made by the build"}' ;;
            """)
        runner.start()
        #expect(await soon { runner.isOver })
        #expect(text("project.lessons.txt") == "Do not look for photos in the web folder, it is made by the build\n")
        #expect(text("orders").contains("Likes short words"))
        let day = try FileManager.default.contentsOfDirectory(atPath: base.appending(path: "log").path)
        #expect(day.count == 1 && text("log/\(day[0])").contains("Order 3: Added photos 4 of 4"))

        let next = Job(words: "Add captions", after: runner.record.job).firstQuestion(lessons: Lessons(file: base.appending(path: "project.lessons.txt")).all)
        for part in ["Learned here before:\n- Do not look for photos", "the last time", "- keep: The text is there\n    test -f a.txt"] {
            #expect(next.contains(part), "\(part)")
        }
        #expect(!next.contains("grep -q gallery"))
    }
}
