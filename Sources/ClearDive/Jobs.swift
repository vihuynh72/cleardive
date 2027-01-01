import Combine
import DiveCore
import Foundation

/// The jobs that go on by themselves in the person's projects, and those that are over.
@MainActor
final class Jobs {
    /// The newest last.
    private(set) var runners: [JobRunner] = []
    /// Something about one of them is different.
    let changes = PassthroughSubject<Void, Never>()
    /// Called once for each job, when it is over.
    var onEnd: (JobRunner) -> Void = { _ in }
    /// Whether anything goes on, so that the app must not stay closed. Also called when nothing has changed.
    var onNeed: (Bool) -> Void = { _ in }
    /// Tests bring their own.
    var tell: (String) async -> Void = { await Away().tell($0) }

    private let folder: URL
    private let projects: () -> [Project], made: URL
    private let parts: JobRunner.Parts

    init(folder: URL = .applicationSupportDirectory.appending(path: "Clear Dive/jobs"), projects: @escaping () -> [Project] = { Project.all() },
         made: URL = Project.made, parts: JobRunner.Parts = .init()) {
        (self.folder, self.projects, self.made, self.parts) = (folder, projects, made, parts)
    }

    var going: [JobRunner] { runners.filter { !$0.isOver } }

    /// Goes on with what was going on when the app was closed.
    func resume() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for runner in folders.compactMap({ JobRunner(in: $0, parts: parts) }).sorted(by: { $0.record.began < $1.record.began }) { add(runner) }
        onNeed(!going.isEmpty)
    }

    /// The app quits. What is going on goes on without it.
    func leave() { for runner in runners { runner.leave() } }

    /// More than that at a time, and the Mac is of no use to the person any more.
    private static let most = 3
    /// In gigabytes. A build can take several, and a full disk harms more than this work.
    private static let leastSpace = 10

    /// Works on a project, by the name that the person gives it. With "new" in front of the name it begins the project too. There
    /// is one job for each, so what they say later is added to it until they have its result. The wishes "stop" and "go on" are
    /// about that job.
    /// What it throws is in words for the model, which may know better which project is meant.
    func work(on name: String, _ wish: String) throws {
        let all = projects(), isNew = name.lowercased().hasPrefix("new ")
        guard let project = isNew ? Project(new: String(name.dropFirst(4)), in: made) : Project.named(name, in: all) else {
            let list = all.prefix(30).map { $0.names.count > 1 ? "\($0.names[0]) (\($0.names[1]))" : $0.names[0] }
            throw DeskError.refused("There is no project called \"\(name)\". There are: \(list.joined(separator: ", ")).")
        }
        guard !isNew || !FileManager.default.fileExists(atPath: project.folder.path) else {
            throw DeskError.refused("There is something called \"\(project.names[0])\" in \(made.path) already.")
        }
        let called = project.names[0], runner = runners.last { $0.record.project == project.folder }
        switch wish.lowercased() {
        case "stop":
            guard let runner, !runner.isOver else { throw DeskError.refused("No work is going on in \(called).") }
            Task { await runner.stop() }
            return
        case "go on":
            guard let runner, runner.isOver, runner.record.job.state != .done else { throw DeskError.refused("Nothing has stopped in \(called).") }
            return goOn(with: runner)
        case "put it in":
            guard let runner, runner.isOver, runner.record.commits > 0 else { throw DeskError.refused("There is nothing to put into \(called) yet.") }
            Task { await putIn(runner) }
            return
        default: break
        }
        if let runner {
            Task {
                guard await runner.isIn else { return goOn(with: runner, wish) }
                try? begin(wish, in: project, isNew: false)
            }
        } else {
            try begin(wish, in: project, isNew: isNew)
        }
    }

    private func begin(_ wish: String, in project: Project, isNew: Bool) throws {
        let called = project.names[0]
        guard going.count < Self.most else { throw DeskError.refused("Work is going on in \(Self.most) projects already, which is the most at a time.") }
        let free = (try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
        guard free / 1_000_000_000 >= Self.leastSpace else {
            throw DeskError.refused("Only \(free / 1_000_000_000) GB are free on this Mac, and the work needs \(Self.leastSpace).")
        }
        let time = Date.now.formatted(.verbatim("\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)", timeZone: .current, calendar: .current))
        let words = wish.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.prefix(5).joined(separator: "-").prefix(40)
        let last = runners.last { $0.record.project == project.folder }?.record.job
        add(JobRunner(Job(words: wish, after: last), project: project.folder, isNew: isNew, branch: "clear-dive/\(words)-\(time)", in: folder.appending(path: "\(called)-\(time)"), parts: parts))
    }

    /// Forgets one that is over. The branch with its result stays in the project.
    func remove(_ runner: JobRunner) {
        guard runner.isOver else { return }
        runners.removeAll { $0 === runner }
        try? FileManager.default.removeItem(at: runner.folder)
        changes.send()
    }

    func stopAll() { for runner in going { Task { await runner.stop() } } }

    /// Those that the person has stopped, or that need them.
    var resting: [JobRunner] { runners.filter { $0.isOver && $0.record.job.state != .done } }

    func goOnAll() { for runner in resting { goOn(with: runner) } }

    private func goOn(with runner: JobRunner, _ text: String? = nil) {
        Task {
            await runner.hear(text)
            watch(runner)
        }
    }

    private func add(_ runner: JobRunner) {
        runners.append(runner)
        // One that is over may still have something to bring home.
        runner.start()
        if !runner.isOver { return watch(runner) }
        // The app was closed before they knew.
        if runner.record.isTold != true { say(runner) }
    }

    /// Whoever is there sees it in the notch, and whoever is away gets it as a text.
    private func say(_ runner: JobRunner) {
        onEnd(runner)
        Task {
            await tell(runner.report)
            runner.wasTold()
        }
    }

    private func putIn(_ runner: JobRunner) async {
        await runner.putIn()
        runner.isOver ? onEnd(runner) : watch(runner)
    }

    private func watch(_ runner: JobRunner) {
        var isResting = false
        runner.onChange = { [weak self, weak runner] in
            guard let self, let runner else { return }
            changes.send()
            // Days can pass before the plan starts afresh, and nobody shall wonder.
            let rests = (runner.record.pausedUntil?.timeIntervalSinceNow ?? 0) > 7200
            if rests, !isResting { Task { await self.tell(runner.news) } }
            isResting = rests
            guard runner.isOver else { return }
            runner.onChange = {}
            onNeed(!going.isEmpty)
            // It has brought together what both have changed, because the person wants to have it.
            if runner.record.wantsIn == true, runner.record.job.state == .done { return _ = Task { await self.putIn(runner) } }
            say(runner)
        }
        changes.send()
        onNeed(true)
    }

    /// What the notch says when somebody asks. Without anything going on it is about the last one.
    var news: String {
        guard !going.isEmpty else { return runners.last?.news ?? "No work is going on" }
        return going.map(\.news).joined(separator: ", ")
    }
}

extension JobRunner {
    /// For somebody who reads it elsewhere.
    var report: String {
        if case .stuck(let why) = record.job.state { return "\(news). \(why)" }
        if record.isNew == true { return "\(news). It is in \(record.project.path)." }
        return record.commits > 0 ? "\(news). The work is on the branch \(record.branch)." : news
    }

    var name: String { record.project.lastPathComponent }

    /// How it stands, for a model that has to know what the person can mean by "I like it, take it".
    var brief: String {
        let waits = isOver && record.commits > 0 && record.isIn != true
        return "\(news), in \(record.project.path)" + (waits ? ". Its result is not in the project yet, and this takes it over there: work \(name): put it in" : "")
    }

    /// How it stands, in a few words.
    var news: String {
        let checks = "\(record.job.passing) of \(record.job.checks.count)"
        if let what = record.waitsFor {
            // It looks every minute whether there is space or power again, which says nothing to anybody.
            let end = record.pausedUntil.flatMap { $0.timeIntervalSinceNow > 120 ? $0 : nil }
            return "\(name) waits for \(what)" + (end.map { ", until \($0.formatted(.dateTime.weekday().hour().minute()))" } ?? "")
        }
        if record.isIn == true { return "\(name) has it now. Nothing was pushed" }
        if let note = record.note { return "\(name) is done, \(checks). \(note)" }
        return switch record.job.state {
        case .planning: record.job.checks.isEmpty ? "\(name): finding out what has to be true" : "\(name): \(checks), looking for what is missing"
        case .working: "\(name): \(checks)"
        case .done: "\(name) is done, \(checks)" + (record.job.unchecked?.first.map { ". Not checked: \($0)" } ?? "")
        case .stuck: record.job.checks.isEmpty ? "\(name) is stuck" : "\(name) is stuck at \(checks)"
        case .stopped: "\(name) has stopped" + (record.job.checks.isEmpty ? "" : " at \(checks)")
        }
    }
}
