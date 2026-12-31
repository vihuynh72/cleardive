import DiveCore
import Foundation

/// Carries a job through with sessions of Claude Code, until its checks pass or nothing helps any more. It runs the checks
/// itself, because what a session says about its own work proves nothing.
@MainActor
final class JobRunner {
    /// What is kept in the folder of the job, so that it goes on after a restart.
    struct Record: Codable, Equatable {
        var job: Job
        let project: URL
        var branch: String
        /// Nil in a file from before there were any.
        var isNew: Bool?
        /// By which Claude Code knows the conversation that is going on, and how far its output was read.
        var session = UUID().uuidString.lowercased(), place: UInt64 = 0
        /// Whether an order is out and not answered yet.
        var isWaiting = false
        var isStrong = false
        /// It rests until then.
        var pausedUntil: Date?
        // A job can be older than the app, so everything that was added later is optional.
        /// The order that is out, because it may have to be given again.
        var order: String?
        /// What it cannot go on without, such as "space on this Mac".
        var waitsFor: String?
        /// Whether the first checks were sent back once, because they said something else than they should.
        var isCorrected: Bool?
        /// The person wants the result in the project, and whether it is there.
        var wantsIn: Bool?, isIn: Bool?
        /// Something that the person has to know about it.
        var note: String?
        /// Whether they were told how it has ended.
        var isTold: Bool?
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
        /// How long one check may take. A command of the session gets no more either.
        var limit = Duration.seconds(600)
        var glance = Duration.milliseconds(500)
        /// A command can run for ten minutes without a word. After more than that nothing comes any more.
        var patience = Duration.seconds(900)
        /// After that long an order ends, and the checks say how far it has come.
        var longest = Duration.seconds(7200)
        /// After trouble with the network or the servers, twice as long every time. So often in a row it takes a whole night.
        var pause = Duration.seconds(10), mostTrouble = 100
        /// How many bytes are free. With less than that it waits, because a full disk harms more than this work.
        var space: @Sendable (URL) -> Int = { (try? $0.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity) ?? .max }
        var leastSpace = 5_000_000_000
        /// Nobody wants to find an empty Mac in the morning either.
        var battery: @Sendable () -> Double? = { Power.battery }, leastBattery = 0.2
        /// How often it looks whether that is over.
        var look = 60.0
        var about: () -> [String] = { AboutMe().facts }, log = WorkLog()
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
        WorkSession(folder: folder.appending(path: record.session), copy: isAsking ? glass : copy.folder, id: record.session)
    }
    /// Somebody who does not do the work is asked something. They get a copy of the copy.
    private var isAsking: Bool { record.job.state == .planning }
    private var glass: URL { folder.appending(path: "look/\(record.project.lastPathComponent)") }
    /// The Mac must not fall asleep because nobody touches it. But it may while there is nothing to do but wait.
    private var awake: NSObjectProtocol? {
        didSet { if let oldValue { ProcessInfo.processInfo.endActivity(oldValue) } }
    }

    /// Nil when there is no job in the folder.
    init?(in folder: URL, parts: Parts = Parts()) {
        guard let record = Self.record(in: folder) else { return nil }
        (self.folder, self.record, self.parts) = (folder, record, parts)
    }

    private static func record(in folder: URL) -> Record? {
        try? JSONDecoder().decode(Record.self, from: Data(contentsOf: folder.appending(path: "job.json")))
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
        // A second copy of this app must not give orders too. The lock goes with the app, however that ends.
        var lock: Int32 = -1
        while lock < 0, !Task.isCancelled {
            lock = Darwin.open(folder.appending(path: "lock").path, O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
            if lock < 0 { try? await Task.sleep(for: parts.pause) }
        }
        defer { Darwin.close(lock) }
        // The other one can have come further meanwhile.
        record = Self.record(in: folder) ?? record
        stayAwake()
        defer { awake = nil }
        // Their shell can take a second to answer, and nobody is to wait for it.
        programs = await Task.detached { [parts] in parts.path() }.value
        do {
            if !FileManager.default.fileExists(atPath: copy.folder.path) {
                doing = "Copying the project"
                try await copy.make()
            }
            if record.job.checks.isEmpty, !record.isWaiting { give(record.job.firstQuestion(lessons: lessons.all, about: parts.about()), for: record.job, isNew: true) }
            while !isOver {
                // Without an order, the app was closed while it ran the checks.
                let answer = record.isWaiting ? try await answer() : WorkAnswer()
                try await isAsking ? take(plan: answer) : next(after: answer)
            }
        } catch {
            // When the app quits, whatever it is running ends too, and that is no failure.
            if !Task.isCancelled { await finish(.stuck(error.localizedDescription)) }
        }
    }

    private func stayAwake() {
        awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "Clear Dive works on a job")
    }

    func wasTold() { record.isTold = true }

    /// The app quits. The session goes on by itself, and the next start of the app finds it again.
    func leave() { work?.cancel() }

    /// The person says stop. What was saved comes home, and the rest stays in the copy.
    func stop() async {
        work?.cancel()
        await work?.value
        guard !isOver else { return }
        await finish(.stopped)
        start()
    }

    /// The person has said more about it, or only that it should go on.
    func hear(_ text: String?) async {
        work?.cancel()
        await work?.value
        work = nil
        await close()
        var job = record.job
        goOn(with: job.hear(text), job)
    }

    private func goOn(with next: Job.Next, _ job: Job) {
        switch next {
        case .order(let words, _), .ask(let words, _), .startAfresh(let words):
            (record.ended, record.isCorrected, record.isIn, record.note, record.isTold) = (nil, nil, nil, nil, nil)
            give(words, for: job, isNew: true)
            start()
        case .end: break
        }
    }

    /// Whether what it was about is over for the person too, so that the next wish begins something new.
    var isIn: Bool { get async { record.job.state == .done ? await copy.isIn : false } }

    /// The person wants the result in the project. Where both have changed the same, the job brings that together first.
    func putIn() async {
        do {
            let new = await copy.newToGit(), both = try await copy.putIn()
            guard !both.isEmpty else {
                let note = new.isEmpty ? nil : "New in git: \(new.prefix(3).joined(separator: ", "))\(new.count > 3 ? " and \(new.count - 3) more" : "")"
                return (record.isIn, record.wantsIn, record.note) = (true, nil, note)
            }
            record.wantsIn = true
            if !FileManager.default.fileExists(atPath: copy.folder.path) { try await copy.make() }
            try await copy.fetchTheirs()
            var job = record.job
            goOn(with: job.bringTogether(both), job)
        } catch {
            (record.note, record.wantsIn) = (error.localizedDescription, nil)
        }
    }

    /// Takes what somebody has found out who only looked: what has to be true, or what is still missing.
    private func take(plan answer: WorkAnswer) async throws {
        guard let plan = answer.read(JobPlan.self) else { throw WorkCopy.Failure(errorDescription: "There is no plan.") }
        doing = "Trying the checks"
        let checks = await tried(record.job.checks(with: plan))
        try Task.checkCancellation()
        if record.isCorrected != true, let words = record.job.corrections(to: plan, checks) {
            record.isCorrected = true
            return give(words, for: record.job)
        }
        var job = record.job
        let next = job.take(plan, checks)
        try await carryOut(next, job)
    }

    private func next(after answer: WorkAnswer) async throws {
        doing = "Running the checks"
        let checks = await tried(record.job.checks, all: false), report = answer.read(WorkReport.self) ?? WorkReport()
        try Task.checkCancellation()
        var job = record.job
        let next = job.take(checks, after: report)
        // From red to green, and not what somebody only thinks.
        if record.job.hasStumbled, job.passing > record.job.passing { lessons.add(report.lesson ?? "") }
        parts.log.write("Order \(record.job.orders): \(report.did) \(job.passing) of \(job.checks.count), \(Int((used ?? 0) * 100))% of the plan", for: name)
        try await carryOut(next, job, did: report.did)
    }

    /// Beside the jobs, because it outlives them.
    private var lessons: Lessons { Lessons(file: folder.deletingLastPathComponent().appending(path: "\(name).lessons.txt")) }

    /// The job counts as it is now only once all is saved, because the app can be closed at any moment.
    private func carryOut(_ next: Job.Next, _ job: Job, did: String = "") async throws {
        switch next {
        case .order(_, true), .ask(_, true), .end(true):
            try await copy.keep(did.split(separator: "\n").first.map(String.init) ?? "Go a step further")
            await bringHome()
        default: break
        }
        switch next {
        // Whoever has only looked does not do the work.
        case .order(let words, _): give(words, for: job, isNew: isAsking)
        case .ask(let words, _): give(words, for: job, isNew: true)
        case .startAfresh(let words):
            try await copy.undo()
            give(words, for: job, isNew: true, isStrong: true)
        case .end:
            record.job = job
            record.job.state = .working
            await finish(job.state)
        }
    }

    private func bringHome() async {
        switch await copy.bringHome() {
        case .there(let commits): (record.commits, record.isAway) = (commits, false)
        case .waits: record.isAway = true
        case .parted:
            // Theirs stays as it is, and all of this goes beside it.
            record.branch += "-2"
            return await bringHome()
        }
        tidyUp()
    }

    /// Once the branch is in the project, the copy is only in the way.
    private func tidyUp() {
        if record.job.state == .done, !record.isAway { try? FileManager.default.removeItem(at: copy.folder.deletingLastPathComponent()) }
    }

    private func finish(_ state: Job.State) async {
        await close()
        await bringHome()
        (record.job.state, record.ended, record.isWaiting) = (state, .now, false)
        (record.pausedUntil, record.waitsFor) = (nil, nil)
        doing = ""
        tidyUp()
    }

    /// One after the other, because two that start the same server would get in each other's way. Those that are still open come
    /// first. When none of them has come true, there is nothing to save, and without `all` the others are not run.
    private func tried(_ checks: [Job.Check], all: Bool = true) async -> [Job.Check] {
        let open = checks.indices.filter { !checks[$0].passes }, others = checks.indices.filter { checks[$0].passes }
        var checks = checks
        for i in open + others where !Task.isCancelled {
            if !all, checks[i].passes, !open.contains(where: { checks[$0].passes }) { break }
            let run = { [copy, path, parts] in await Shell.run(checks[i].script, in: copy.folder, fence: .init(folders: [copy.folder]), path: path, limit: parts.limit) }
            var outcome = await run()
            // An old test can fail by accident, for one because the Mac is busy. So what was true has to fail twice.
            if checks[i].passes, outcome.code != 0 { outcome = await run() }
            checks[i].passes = outcome.code == 0 && !outcome.isLate
            checks[i].output = checks[i].passes ? "" : outcome.output + (outcome.isLate ? "\nIt took longer than \(parts.limit)." : "")
        }
        return checks
    }

    // MARK: - The session

    /// Writes an order down, and `answer` gives it. So it makes no difference whether the app is closed in between. A new
    /// conversation has to be told all that somebody needs who was not there before.
    private func give(_ words: String, for job: Job, isNew: Bool = false, isStrong: Bool = false) {
        var next = record
        (next.job, next.order, next.isWaiting) = (job, words, true)
        if isNew { (next.session, next.place, next.isStrong) = (UUID().uuidString.lowercased(), 0, isStrong) }
        record = next
        if isNew { try? FileManager.default.removeItem(at: glass) }
    }

    private func open() async throws {
        guard let program = parts.program() else { throw WorkCopy.Failure(errorDescription: "Claude Code is not installed") }
        if isAsking, !FileManager.default.fileExists(atPath: glass.path) { try await copy.look(in: glass) }
        let engine = isAsking || record.isStrong ? parts.strong : parts.worker
        // One that has written something has begun, and Claude Code begins none twice.
        try session.start(program, model: engine.model, effort: engine.effort, name: "Clear Dive: \(record.project.lastPathComponent)",
                          schema: isAsking ? JobPlan.schema : WorkReport.schema, tools: isAsking ? "Bash,Read" : "Bash,Read,Edit,Write",
                          resumes: record.place > 0, path: path)
    }

    /// Ends the session, and with it whatever it has left running. A server would answer the checks with old code.
    private func close() async {
        session.end()
        for _ in 0..<40 where session.isAlive { try? await Task.sleep(for: .milliseconds(50)) }
        await Shell.endAll(in: folder)
    }

    /// Gives the order that is out, and waits for its end, however often something gets in the way. The session ends with it,
    /// and the next order goes on with the conversation.
    private func answer() async throws -> WorkAnswer {
        // On a clock that stands still while the Mac sleeps, or every session would look dead afterwards.
        let begin = SuspendingClock.now
        var pause = parts.pause, heard = begin, troubles = 0, silent = 0
        // After a restart of the app it can still be at it.
        var isOut = session.isAlive, hasBegun = isOut, words = record.order ?? "Look at what is there, and go on."
        while true {
            try await rest()
            var trouble: String?
            if !isOut {
                do { try await open() } catch { trouble = error.localizedDescription }
                session.order(words)
                (isOut, hasBegun, heard) = (true, false, .now)
            }
            let session = session, wasAlive = session.isAlive, before = record.place
            for line in session.read(from: &record.place) {
                switch line {
                case .began(let wrong?):
                    await close()
                    throw WorkCopy.Failure(errorDescription: "Claude Code did not start as it should: \(wrong).")
                case .began: hasBegun = true
                case .doing(let what): (doing, silent, record.waitsFor) = (what, 0, nil)
                case .used(let part, let until):
                    used = part
                    if let until { (record.pausedUntil, record.waitsFor) = (until, "your Claude plan") }
                case .usedUp(let until): (record.pausedUntil, record.waitsFor) = (until ?? .now + 1800, "your Claude plan")
                case .ended(let answer):
                    guard let why = answer.trouble else {
                        await close()
                        // Checks can be run again. What somebody has found out would be lost with the app.
                        (record.isWaiting, record.waitsFor) = (isAsking, nil)
                        return answer
                    }
                    trouble = why
                }
            }
            // Also a line that is not for us, such as that it tries again to reach the server.
            if record.place != before { heard = .now }
            if record.pausedUntil == nil, let what = missing { (record.pausedUntil, record.waitsFor) = (.now + parts.look, what) }
            if record.pausedUntil != nil {
                // One that went on would cost money where paid use is switched on.
                session.interrupt()
                await close()
            } else if trouble != nil || !wasAlive {
                // The network, the servers, a crash, or a restart of the Mac. That says nothing about the work, so it does not
                // count as an attempt.
                troubles += 1
                guard troubles < parts.mostTrouble else {
                    throw WorkCopy.Failure(errorDescription: "Claude Code does not get through: \(trouble ?? "it ends at once")")
                }
                (doing, record.waitsFor) = (trouble ?? "", "Claude")
                await close()
                try await Task.sleep(for: pause)
                pause = min(pause * 2, .seconds(300))
                // The servers are not to blame when it does not even begin, or just ends. After three times it gets a new
                // conversation.
                if !hasBegun || trouble == nil { silent += 1 }
                if silent == 3 { (silent, record.session, record.place) = (0, UUID().uuidString.lowercased(), 0) }
            } else if .now - begin > parts.longest {
                await close()
                record.isWaiting = false
                return WorkAnswer()
            } else {
                if .now - heard > parts.patience {
                    session.interrupt()
                    heard = .now
                }
                try await Task.sleep(for: parts.glance)
                continue
            }
            isOut = false
            let order = record.order ?? "", why = trouble.map { "Something broke off your last turn: \($0)." } ?? "You were cut off."
            words = record.place > 0 ? "\(why) Look at what is there, and go on with your order:\n\n\(order)"
                : record.job.told(again: order) + "\n\nSomebody else has begun with it and was cut off. Look at what is there first."
        }
    }

    /// What the Mac has too little of.
    private var missing: String? {
        if parts.space(folder) < parts.leastSpace { return "space on this Mac" }
        return (parts.battery() ?? 1) < parts.leastBattery ? "power, so plug the Mac in" : nil
    }

    private func rest() async throws {
        try Task.checkCancellation()
        while let end = record.pausedUntil {
            awake = nil
            // The clock on the wall counts, because the Mac can sleep meanwhile.
            while end > .now { try await Task.sleep(for: min(.seconds(60), .seconds(end.timeIntervalSinceNow))) }
            let what = missing
            (record.pausedUntil, record.waitsFor) = (what.map { _ in .now + parts.look }, what)
            stayAwake()
        }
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
