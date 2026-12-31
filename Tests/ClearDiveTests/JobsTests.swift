import DiveCore
import Foundation
import Testing
@testable import ClearDive

/// With sessions that never answer, because this is about the list and not about the work.
@MainActor @Suite(.timeLimit(.minutes(1)), .onAScreen) final class JobsTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: "jobs-\(UUID())")
    private let site: Project, game: Project

    init() async throws {
        site = Project(folder: base.appending(path: "personal-website"), names: ["personal-website"])
        game = Project(folder: base.appending(path: "break-reminder"), names: ["break-reminder", "Pit Stop"])
        for project in [site, game] {
            try FileManager.default.createDirectory(at: project.folder, withIntermediateDirectories: true)
            _ = await Shell.run("git init -q && git config user.name Sam && git config user.email sam@example.com && echo x > x && git add . && git commit -qm start",
                                in: project.folder, path: "/usr/bin:/bin", limit: .seconds(20))
        }
        let script = "#!/bin/sh\nwhile read -r line; do case $line in *end_session*) exit ;; esac; done"
        try script.write(to: base.appending(path: "claude"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.appending(path: "claude").path)
    }

    deinit {
        // A session goes on without the app, and so it would without the test.
        let end = try? Process.run(URL(filePath: "/usr/bin/pkill"), arguments: ["-f", base.lastPathComponent])
        end?.waitUntilExit()
        try? FileManager.default.removeItem(at: base)
    }

    private func jobs() -> Jobs {
        Jobs(folder: base.appending(path: "jobs"), projects: { [site, game] in [site, game] }, made: base.appending(path: "made"),
             parts: .init(program: { [base] in base.appending(path: "claude") }, path: { "/usr/bin:/bin" }, glance: .milliseconds(20), battery: { nil }, about: { [] }, log: WorkLog(folder: base.appending(path: "log"))))
    }

    private func soon(_ isTrue: () -> Bool) async -> Bool {
        for _ in 0..<1000 where !isTrue() { try? await Task.sleep(for: .milliseconds(10)) }
        return isTrue()
    }

    private func refusal(_ act: () throws -> Void) -> String {
        do { try act() } catch DeskError.refused(let why) { return why } catch { return "\(error)" }
        return "none"
    }

    @Test func worksOnAProjectByItsNameUntilItIsStopped() async throws {
        let jobs = jobs()
        #expect(jobs.news == "No work is going on")
        // The model gets to know which ones there are.
        #expect(refusal { try jobs.work(on: "the game", "x") }.contains("personal-website, break-reminder (Pit Stop)"))
        try jobs.work(on: "Pit Stop", "Add a night mode, please")
        let runner = try #require(jobs.going.first)
        #expect(runner.record.project == game.folder && runner.record.branch.hasPrefix("clear-dive/add-a-night-mode-please-"))
        #expect(jobs.news == "break-reminder: finding out what has to be true")
        #expect(refusal { try jobs.work(on: "break reminder", "go on") }.contains("Nothing has stopped"))
        #expect(refusal { try jobs.work(on: "personal website", "stop") }.contains("No work"))
        #expect(await soon { runner.record.isWaiting })

        var ended: [String] = []
        jobs.onEnd = { ended.append($0.name) }
        try jobs.work(on: "Pit Stop", "Stop")
        #expect(await soon { jobs.going.isEmpty })
        #expect(ended == ["break-reminder"] && jobs.news == "break-reminder has stopped")

        // It is still the same job, whether it only goes on or gets another wish.
        try jobs.work(on: "break reminder", "Go on")
        #expect(await soon { jobs.going.count == 1 && runner.record.isWaiting })
        try jobs.work(on: "Pit Stop", "And a sound")
        #expect(await soon { runner.record.job.later == ["And a sound"] && runner.record.order?.contains("And a sound") == true })
        #expect(jobs.runners.count == 1 && jobs.resting.isEmpty)
        jobs.stopAll()
        #expect(await soon { ended.count == 2 && jobs.resting.count == 1 })
        jobs.goOnAll()
        #expect(await soon { jobs.resting.isEmpty })
        jobs.stopAll()
        #expect(await soon { jobs.going.isEmpty })
    }

    @Test func beginsAProject() async throws {
        let jobs = jobs(), made = base.appending(path: "made/dog-walker")
        try FileManager.default.createDirectory(at: base.appending(path: "made/notes"), withIntermediateDirectories: true)
        #expect(refusal { try jobs.work(on: "new Notes", "x") }.contains("already"))
        #expect(refusal { try jobs.work(on: "new !", "x") }.contains("no project called"))
        try jobs.work(on: "new Dog Walker", "Make a site for it")
        let runner = try #require(jobs.going.first)
        #expect(runner.record.project == made && runner.record.isNew == true && runner.name == "dog-walker")
        #expect(await soon { runner.record.isWaiting })
        #expect(try FileManager.default.contentsOfDirectory(atPath: made.path) == [".git"])
        jobs.stopAll()
        #expect(await soon { jobs.going.isEmpty })
    }

    @Test func goesOnAfterARestart() async throws {
        let before = jobs()
        try before.work(on: "personal website", "Add a gallery")
        #expect(await soon { before.going.first?.record.isWaiting == true })
        before.leave()
        let after = jobs()
        after.resume()
        #expect(after.going.map(\.name) == ["personal-website"] && after.going.first?.record.isWaiting == true)
        after.stopAll()
        #expect(await soon { after.going.isEmpty })
        // What is over stays in the list, but nothing goes on with it.
        let last = jobs()
        last.resume()
        #expect(last.runners.count == 1 && last.going.isEmpty)
    }

    /// The app can be closed between the end of a job and the morning.
    @Test func tellsWhatNobodyHasHeardYet() async throws {
        let before = jobs()
        before.tell = { _ in try? await Task.sleep(for: .seconds(60)) }
        var needs: [Bool] = []
        before.onNeed = { needs.append($0) }
        try before.work(on: "Pit Stop", "Add a night mode")
        before.stopAll()
        #expect(await soon { before.going.isEmpty })
        #expect(needs.first == true && needs.last == false)

        var told: [String] = []
        for _ in 0..<2 {
            let after = jobs()
            after.tell = { told.append($0) }
            after.resume()
            #expect(await soon { after.runners.first?.record.isTold == true })
        }
        #expect(told == ["break-reminder has stopped"])
    }

    @Test func saysWhatToDoBeforeALongNight() {
        #expect(Power.advice(battery: nil, sleepsWhenClosed: false) == nil)
        #expect(Power.advice(battery: 0.8, sleepsWhenClosed: true)?.contains("lid") == true)
    }

    private func runner(_ state: Job.State, passing: Int, of all: Int) throws -> JobRunner {
        var job = Job(words: "Add a contact form")
        job.state = state
        job.checks = (0..<all).map { Job.Check(claim: "The contact form sends mail \($0 + 1)", script: "", kind: .new) }
        for i in 0..<passing { job.checks[i].passes = true }
        var record = JobRunner.Record(job: job, project: site.folder, branch: "x")
        (record.began, record.ended) = (Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 11460))
        let folder = base.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: folder.appending(path: "job.json"))
        return try #require(JobRunner(in: folder))
    }

    @Test func tellsTheNotchHowFarTheyAreAndHowTheyEnd() throws {
        #expect(try runner(.planning, passing: 0, of: 0).row == .init(name: "personal-website", now: "planning", done: 0, all: 0))
        #expect(try runner(.working, passing: 6, of: 14).row == .init(name: "personal-website", now: "The contact form sends mail 7", done: 6, all: 14))
        #expect(try runner(.stuck("Not done: the last one"), passing: 9, of: 14).row.isStuck)
        #expect(try runner(.planning, passing: 14, of: 14).row.now == "a second look")
        #expect(try runner(.done, passing: 14, of: 14).result == .did("personal-website is done", proof: "14 of 14 checks pass", took: 11460))
        #expect(try runner(.stuck("Not done: the last one"), passing: 9, of: 14).result == .trouble("personal-website is stuck. Not done: the last one", after: 11460))
    }
}
