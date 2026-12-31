import DiveCore
import Foundation

/// Carries a job through with sessions of Claude Code, until its checks pass or nothing helps any more. It runs the checks
/// itself, because what a session says about its own work proves nothing.
@MainActor
final class JobRunner {
    /// What is kept in the folder of the job, so that it goes on after a restart.
    struct Record: Codable, Equatable {
        var job: Job
        let project: URL, branch: String
        /// Nil in a file from before there were any.
        var isNew: Bool?
        /// By which Claude Code knows the conversation that is going on, and how far its output was read.
        var session = UUID().uuidString.lowercased(), place: UInt64 = 0
        /// Whether an order is out and not answered yet.
        var isWaiting = false
        var isStrong = false
        /// The Claude plan is used up, or nearly, until then.
        var pausedUntil: Date?
        /// Files in the project that the person has not committed, which stay out of the work.
        var leftOut = 0
        /// How many commits the branch in the project is ahead.
        var commits = 0
        /// Whether the last ones are only in the copy, because git leaves a branch alone that the person is looking at.
        var isAway = false
        var began = Date.now
        var ended: Date?
    }

    /// Tests bring their own.
    struct Parts {
        var program: @Sendable () -> URL? = { ClaudePlan.find() }
        var path: @Sendable () -> String = { Shell.path }
        /// For the work itself, and for the question what has to be true in the end and for a last attempt.
        var worker = (model: "claude-sonnet-5-6", effort: "medium"), strong = (model: "claude-opus-5-6", effort: "high")
        /// How long one check may take.
        var limit = Duration.seconds(180)
        var glance = Duration.milliseconds(500)
        /// A command can run for ten minutes without a word. After more than that nothing comes any more.
        var patience = Duration.seconds(900)
        /// After trouble with the network or the servers, twice as long every time. So often in a row it takes a whole night.
        var pause = Duration.seconds(10), mostTrouble = 100
        /// How much of the plan it may use. The rest is for the person.
        var mostUsed = 0.9
    }

    let folder: URL
    private(set) var record: Record { didSet { if record != oldValue { save() } } }
    /// What the session does now, in a few words.
    private(set) var doing = "" { didSet { onChange() } }
    /// How much of the Claude plan is used, from 0 to 1.
    private(set) var used: Double?
    var onChange: () -> Void = {}

    private let parts: Parts
    /// Where the programs of this person are.
    private var programs = ""
    private var work: Task<Void, Never>?
    /// Named like the project, because some programs go by that. The folder around it can be seen by the session, so it is one
    /// of its own.
    private var copy: WorkCopy {
        WorkCopy(project: record.project, folder: folder.appending(path: "work/\(record.project.lastPathComponent)"), branch: record.branch,
                 isNew: record.isNew == true)
    }
    /// Each session has its own pipe and its own output, so that nothing of an earlier one is read again.
    private var session: WorkSession {
        WorkSession(folder: folder.appending(path: record.session), copy: copy.folder, id: record.session)
    }
    /// The Mac must not fall asleep because nobody touches it. But it may while there is nothing to do but wait.
    private var awake: NSObjectProtocol? {
        didSet { if let oldValue { ProcessInfo.processInfo.endActivity(oldValue) } }
    }

    /// Nil when there is no job in the folder.
    init?(in folder: URL, parts: Parts = Parts()) {
        guard let data = try? Data(contentsOf: folder.appending(path: "job.json")),
              let record = try? JSONDecoder().decode(Record.self, from: data) else { return nil }
        (self.folder, self.record, self.parts) = (folder, record, parts)
    }

    init(_ job: Job, project: URL, isNew: Bool = false, branch: String, in folder: URL, parts: Parts = Parts()) {
        (self.folder, self.parts) = (folder, parts)
        record = Record(job: job, project: project, branch: branch, isNew: isNew)
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? JSONEncoder().encode(record).write(to: folder.appending(path: "job.json"), options: .atomic)
        onChange()
    }

    var isOver: Bool {
        switch record.job.state {
        case .planning, .working: false
        case .done, .stuck, .stopped: true
        }
    }

    // MARK: - The work

    /// Begins the work, or goes on with it after a restart.
    func start() {
        guard work == nil, !isOver || record.isAway else { return }
        work = Task {
            if !isOver { await carryOn() }
            while record.isAway, (try? await Task.sleep(for: parts.pause * 6)) != nil { await bringHome() }
            work = nil
        }
    }

    private func carryOn() async {
        stayAwake()
        defer { awake = nil }
        // Their shell can take a second to answer, and nobody is to wait for it.
        programs = await Task.detached { [parts] in parts.path() }.value
        do {
            if record.job.state == .planning { try await plan() }
            // The app was closed between two orders.
            if !record.isWaiting { try order("You were cut off. Look at what is there, and go on.") }
            while !isOver { try await next(after: answer()) }
        } catch is CancellationError {
        } catch {
            await finish(.stuck(error.localizedDescription))
        }
    }

    private func stayAwake() {
        awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "Clear Dive works on a job")
    }

    /// The app quits. The session goes on by itself, and the next start of the app finds it again.
    func leave() { work?.cancel() }

    /// The person says stop. What was saved comes home, and the rest is gone.
    func stop() async {
        work?.cancel()
        await work?.value
        guard !isOver else { return }
        session.interrupt()
        try? await copy.undo()
        await finish(.stopped)
        start()
    }

    /// Finds out how to tell that the work is done.
    private func plan() async throws {
        if !FileManager.default.fileExists(atPath: copy.folder.path) {
            doing = "Copying the project"
            record.leftOut = try await copy.make()
        }
        if !record.isWaiting { try order(JobPlan.order(for: record.job.words)) }
        for _ in 1...2 {
            let answer = try await answer()
            guard let plan = answer.read(JobPlan.self) else { throw WorkCopy.Failure(errorDescription: answer.trouble ?? "There is no plan.") }
            doing = "Trying the checks"
            let checks = await tried(plan.checks.map { Job.Check(claim: $0.claim, script: $0.script, kind: $0.kind) })
            try Task.checkCancellation()
            // Whoever planned was only meant to look.
            try await copy.undo()
            record.job.assumed = plan.assumed
            if record.job.begin(with: checks) {
                session.end()
                return try begin(record.job.firstOrder(), isStrong: false)
            }
            try order(JobPlan.again)
        }
        throw WorkCopy.Failure(errorDescription: "I found no way to check when this is done.")
    }

    private func next(after answer: WorkAnswer) async throws {
        doing = "Running the checks"
        let checks = await tried(record.job.checks), report = answer.read(WorkReport.self) ?? WorkReport()
        try Task.checkCancellation()
        // It counts only once all is saved, because the app can be closed at any moment.
        var job = record.job
        switch job.take(checks, after: report) {
        case .order(let words, let saves):
            if saves { try await keep(report) }
            record.job = job
            try order(words)
        case .startAfresh(let words):
            session.end()
            try await copy.undo()
            record.job = job
            try begin(words, isStrong: true)
        case .end(let saves):
            if saves { try await keep(report) } else { try await copy.undo() }
            let state = job.state
            job.state = .working
            record.job = job
            await finish(state)
        }
    }

    private func keep(_ report: WorkReport) async throws {
        let what = report.did.split(separator: "\n").first.map(String.init) ?? "Go a step further"
        if try await copy.commit(what) { await bringHome() }
    }

    private func bringHome() async {
        let commits = try? await copy.bringHome()
        (record.commits, record.isAway) = (commits ?? record.commits, commits == nil)
        tidyUp()
    }

    /// Once the branch is in the project, the copy is only in the way.
    private func tidyUp() {
        if record.job.state == .done, !record.isAway { try? FileManager.default.removeItem(at: copy.folder.deletingLastPathComponent()) }
    }

    private func finish(_ state: Job.State) async {
        session.end()
        await bringHome()
        (record.job.state, record.ended, record.isWaiting) = (state, .now, false)
        doing = ""
        tidyUp()
    }

    /// One after the other, because two that start the same server would get in each other's way.
    private func tried(_ checks: [Job.Check]) async -> [Job.Check] {
        var checks = checks
        for i in checks.indices where !Task.isCancelled {
            let outcome = await Shell.run(checks[i].script, in: copy.folder, fence: .init(folders: [copy.folder]), path: path, limit: parts.limit)
            checks[i].passes = outcome.code == 0 && !outcome.isLate
            checks[i].output = checks[i].passes ? "" : outcome.output + (outcome.isLate ? "\nIt took longer than \(parts.limit)." : "")
        }
        return checks
    }

    // MARK: - The session

    private func begin(_ words: String, isStrong: Bool) throws {
        (record.session, record.place, record.isStrong) = (UUID().uuidString.lowercased(), 0, isStrong)
        try order(words)
    }

    private func order(_ words: String) throws {
        try open()
        guard session.order(words) else { throw WorkCopy.Failure(errorDescription: "Claude Code did not take the order.") }
        record.isWaiting = true
    }

    private func open(resumes: Bool = false) throws {
        guard let program = parts.program() else { throw WorkCopy.Failure(errorDescription: "Claude Code is not installed.") }
        let isPlan = record.job.state == .planning, engine = isPlan || record.isStrong ? parts.strong : parts.worker
        try session.start(program, model: engine.model, effort: engine.effort, name: "Clear Dive: \(record.project.lastPathComponent)",
                          schema: isPlan ? JobPlan.schema : WorkReport.schema, tools: isPlan ? "Bash,Read" : "Bash,Read,Edit,Write",
                          resumes: resumes, path: path)
    }

    /// Waits for the end of the order that is going on, however often something gets in the way.
    private func answer() async throws -> WorkAnswer {
        var pause = parts.pause, heard = ContinuousClock.now, troubles = 0
        while true {
            try Task.checkCancellation()
            if let end = record.pausedUntil {
                awake = nil
                // The clock on the wall counts, because the Mac can sleep meanwhile.
                while end > .now { try await Task.sleep(for: min(.seconds(60), .seconds(end.timeIntervalSinceNow))) }
                stayAwake()
                record.pausedUntil = nil
            }
            let session = session, wasAlive = session.isAlive
            for line in session.read(from: &record.place) {
                heard = .now
                switch line {
                case .began(let wrong?): throw WorkCopy.Failure(errorDescription: "Claude Code did not start as it should: \(wrong).")
                case .began: break
                case .doing(let what): doing = what
                case .used(let part, let until):
                    used = part
                    if part >= parts.mostUsed { rest(until) }
                case .usedUp(let until): rest(until)
                case .ended(let answer):
                    guard let trouble = answer.trouble else {
                        record.isWaiting = false
                        return answer
                    }
                    // The network or the servers. That says nothing about the work, so it does not count as an attempt.
                    troubles += 1
                    guard troubles < parts.mostTrouble else { throw WorkCopy.Failure(errorDescription: "Claude Code does not get through: \(trouble)") }
                    doing = trouble
                    try await Task.sleep(for: pause)
                    pause = min(pause * 2, .seconds(300))
                    session.order("Something broke off your last turn: \(trouble). Look at what is there, and go on.")
                }
            }
            if record.pausedUntil != nil { continue }
            if !wasAlive {
                // The Mac was restarted, the session has crashed, or it had to rest. The conversation is still there.
                try open(resumes: true)
                self.session.order("You were cut off. Look at what is there, and go on.")
                heard = .now
            } else if ContinuousClock.now - heard > parts.patience {
                session.interrupt()
                heard = .now
            }
            try await Task.sleep(for: parts.glance)
        }
    }

    /// Ends the session until the plan starts afresh. One that went on would cost money where paid use is switched on.
    private func rest(_ until: Date?) {
        session.interrupt()
        session.end()
        record.pausedUntil = until ?? .now.addingTimeInterval(1800)
    }

    /// The programs of the person, and one of ours in front of them.
    private var path: String {
        let own = folder.appending(path: "bin"), swift = own.appending(path: "swift")
        if !FileManager.default.fileExists(atPath: swift.path) {
            try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            try? Self.swift.write(to: swift, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: swift.path)
        }
        return "\(own.path):\(programs)"
    }

    /// macOS allows no fence inside a fence, and SwiftPM would put up one of its own.
    private static let swift = """
        #!/bin/sh
        case "$1" in build|test|run|package) what=$1; shift; exec /usr/bin/swift "$what" --disable-sandbox "$@" ;; esac
        exec /usr/bin/swift "$@"

        """
}
