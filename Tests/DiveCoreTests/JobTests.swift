import Foundation
import Testing
@testable import DiveCore

@Suite struct JobTests {
    private typealias Check = Job.Check

    private func plan(_ checks: [(String, String, Check.Kind)], drop: [Int] = [], unchecked: [String] = []) -> JobPlan {
        JobPlan(checks: checks.map { .init(claim: $0.0, script: $0.1, kind: $0.2) }, assumed: [], unchecked: unchecked, drop: drop)
    }

    /// The project's own tests, two new things, and one that is kept back.
    private let gallery: [(String, String, Check.Kind)] = [
        ("The tests pass", "npm test", .keep), ("There is a gallery", "curl -f localhost/gallery", .new),
        ("It has every photo", "node photos.js", .new), ("Photos open", "node secret.js", .secret),
    ]

    private func job(after tries: Int = 0) -> Job {
        var job = Job(words: "Add a gallery to my site")
        _ = take(&job, plan(gallery), "+---")
        for _ in 0..<tries { _ = take(&job, "+---", WorkReport(did: "Something")) }
        return job
    }

    // The macro of the tests cannot call something that changes a value.
    private func take(_ job: inout Job, _ plan: JobPlan, _ signs: String) -> Job.Next { job.take(plan, tried(job.checks(with: plan), signs)) }
    private func take(_ job: inout Job, _ signs: String, _ report: WorkReport = WorkReport()) -> Job.Next {
        job.take(tried(job.checks, signs), after: report)
    }

    /// The checks after a run: `+` passes and `-` fails.
    private func tried(_ checks: [Check], _ signs: String) -> [Check] {
        zip(checks, signs).map { check, sign in
            var check = check
            (check.passes, check.output) = (sign == "+", sign == "+" ? "" : "\(check.claim) is wrong")
            return check
        }
    }

    /// The first time they go back. What cannot be used the second time either is not left out without a word.
    @Test func aCheckThatSaysTheWrongThingBeforeTheWorkCountsForNothing() throws {
        var job = Job(words: "x")
        let odd = plan([("a", "", .keep), ("b", "", .keep), ("c", "", .new), ("d", "", .secret)], unchecked: ["How it looks"])
        let text = try #require(job.corrections(to: odd, tried(job.checks(with: odd), "+-+-")))
        #expect(text.contains("\"b\" is there to stay true, but it fails now. It printed:\n    b is wrong") && text.contains("\"c\" is new, but it passes already"))
        #expect(!text.contains("\"a\"") && !text.contains("\"d\"") && job.corrections(to: odd, tried(job.checks(with: odd), "++--")) == nil)
        guard case .order(_, saves: false) = take(&job, odd, "+-+-") else { Issue.record("no order"); return }
        #expect(job.checks.map(\.claim) == ["a", "d"] && job.unchecked == ["How it looks", "b", "c"])

        // Everything is true already, so there is nothing to work for.
        var other = Job(words: "x")
        #expect(other.corrections(to: plan([("a", "", .keep)]), tried([Check(claim: "a", script: "", kind: .keep)], "+"))?.contains("None of them is new") == true)
        #expect(take(&other, odd, "++++") == .end(saves: false) && other.state == .stuck("I found no way to check when this is done."))
    }

    @Test func theFirstOrderSaysAllButTheSecrets() {
        var job = Job(words: "Add a gallery to my site")
        guard case .order(let order, _) = take(&job, plan(gallery), "+---") else { Issue.record("no order"); return }
        for part in ["Add a gallery to my site", "npm test", "node photos.js", "There are 1 more", "Begin with this one: There is a gallery",
                     "1. The tests pass (true already"] {
            #expect(order.contains(part), "\(part)")
        }
        #expect(!order.contains("secret.js") && !order.contains("Photos open") && !order.contains("Others have worked"))
    }

    @Test func savesEveryStepForward() {
        var job = job()
        guard case .order(let next, saves: true) = take(&job, "++--") else { Issue.record("not saved"); return }
        #expect(next.contains("2 of 4") && next.contains("It has every photo is wrong"))
        guard case .order(let last, saves: true) = take(&job, "+++-") else { Issue.record("not saved"); return }
        // What it is about, but not how it is checked nor what that printed.
        #expect(last.contains("Photos open") && !last.contains("is wrong") && !last.contains("secret.js"))
        #expect(take(&job, "++++") == .end(saves: true) && job.state == .done)
    }

    /// The session can say what it likes.
    @Test func aWordIsNoProof() {
        var job = job()
        guard case .order(let order, saves: false) = take(&job, "+---", WorkReport(did: "All done", state: .done)) else {
            Issue.record("believed"); return
        }
        #expect(order.contains("There is a gallery is wrong") && job.state == .working)
    }

    /// One that can never pass would cost all attempts, and the work would look unfinished for ever.
    @Test func somebodyElseLooksAtACheckThatIsSaidToBeWrong() {
        var job = job()
        _ = take(&job, "++--")
        let stuck = WorkReport(did: "Added photos", next: "Check 3 looks for fotos.js", state: .stuck)
        guard case .ask(let question, saves: false) = take(&job, "++--", stuck) else { Issue.record("nobody looked"); return }
        #expect(question.contains("Check 3 looks for fotos.js") && question.contains("3. It has every photo (fails)\n    node photos.js"))
        // With the better one all is well.
        #expect(take(&job, plan([("It has every photo", "node all.js", .new)], drop: [3]), "++++") == .end(saves: true) && job.state == .done)
        #expect(job.checks.map(\.script) == ["npm test", "curl -f localhost/gallery", "node secret.js", "node all.js"])

        // Whoever says so again and again is heard twice.
        var other = self.job(), questions = 0
        for _ in 0..<5 {
            if case .ask = take(&other, "+---", stuck) {
                questions += 1
                guard case .order(let order, saves: false) = take(&other, plan([]), "+---") else { Issue.record("no order"); return }
                #expect(order.contains("Others have worked"))
            }
        }
        #expect(questions == 2 && other.state == .working)
    }

    @Test func nothingMayBreakOnTheWay() {
        var job = job()
        guard case .order(let order, saves: false) = take(&job, "-+--") else { Issue.record("saved"); return }
        #expect(order.contains("not any more: The tests pass") && !order.contains("There is a gallery"))
        // Only when both are right it counts.
        guard case .order(_, saves: true) = take(&job, "++--") else { Issue.record("not saved"); return }
    }

    @Test func triesAnotherWayAndThenLeavesItOut() {
        var job = job(after: 2)
        guard case .startAfresh(let order) = take(&job, "+---", WorkReport(did: "Used a list", next: "It needs a grid")) else {
            Issue.record("went on"); return
        }
        #expect(order.contains("Add a gallery") && order.contains("Used a list It needs a grid") && order.contains("is wrong"))
        guard case .startAfresh(let other) = take(&job, "+---") else { Issue.record("went on"); return }
        #expect(other.contains("Begin with this one: It has every photo") && job.checks[1].isGivenUp)
        // It can still come right with something else.
        #expect(take(&job, "++++") == .end(saves: true) && job.state == .done)
    }

    @Test func givesUpInTheEnd() {
        var job = job(), rounds = 0
        while job.state == .working, rounds < 100 {
            _ = take(&job, "+---")
            rounds += 1
        }
        #expect(rounds == 12 && job.state == .stuck("Not done: There is a gallery, It has every photo, Photos open"))
    }

    /// Two that break each other in turn would go on for ever.
    @Test func hasAnEndInAnyCase() {
        var job = Job(words: "x"), rounds = 0
        _ = take(&job, plan((0..<100).map { ("\($0)", "", .new) }), String(repeating: "-", count: 100))
        while job.state == .working, rounds < 1000 {
            rounds += 1
            _ = take(&job, String(repeating: "+", count: rounds) + String(repeating: "-", count: 100 - rounds))
        }
        #expect(rounds == Job.mostOrders)
    }

    /// The app can be updated while a job goes on, so it has to read what an older one has written.
    @Test func survivesARestartAndAnUpdate() throws {
        var job = job(after: 1)
        job.state = .stuck("Not done: x")
        #expect(try JSONDecoder().decode(Job.self, from: JSONEncoder().encode(job)) == job)
        let old = #"{"words":"x","checks":[],"assumed":[],"state":{"planning":{}},"tries":0,"orders":0}"#
        #expect(try JSONDecoder().decode(Job.self, from: Data(old.utf8)) == Job(words: "x"))
        #expect((try? JSONSerialization.jsonObject(with: Data(JobPlan.schema.utf8))) != nil)
    }
}
