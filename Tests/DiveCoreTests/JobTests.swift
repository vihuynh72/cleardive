import Foundation
import Testing
@testable import DiveCore

@Suite struct JobTests {
    private typealias Check = Job.Check

    /// The project's own tests, two new things, and one that is kept back.
    private func job(after tries: Int = 0) -> Job {
        var job = Job(words: "Add a gallery to my site")
        let checks = [Check(claim: "The tests pass", script: "npm test", kind: .keep), Check(claim: "There is a gallery", script: "curl -f localhost/gallery", kind: .new),
                      Check(claim: "It has every photo", script: "node photos.js", kind: .new), Check(claim: "Photos open", script: "node secret.js", kind: .secret)]
        #expect(begin(&job, tried(checks, "+---")))
        _ = job.firstOrder()
        for _ in 0..<tries { _ = job.take(tried(job.checks, "+---"), after: WorkReport(did: "Something")) }
        return job
    }

    // The macro of the tests cannot call something that changes a value.
    private func begin(_ job: inout Job, _ checks: [Check]) -> Bool { job.begin(with: checks) }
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

    @Test func aCheckThatSaysTheWrongThingBeforeTheWorkIsLeftOut() {
        var job = Job(words: "x")
        let checks = [Check(claim: "a", script: "", kind: .keep), Check(claim: "b", script: "", kind: .keep),
                      Check(claim: "c", script: "", kind: .new), Check(claim: "d", script: "", kind: .secret)]
        #expect(begin(&job, tried(checks, "+-+-")) && job.checks.map(\.claim) == ["a", "d"])
        // Everything is true already, so there is nothing to work for.
        #expect(!begin(&job, tried(checks, "++++")))
    }

    @Test func theFirstOrderSaysAllButTheSecrets() {
        var job = job()
        let order = job.firstOrder()
        for part in ["Add a gallery to my site", "npm test", "node photos.js", "There are 1 more", "Begin with this one: There is a gallery"] {
            #expect(order.contains(part), "\(part)")
        }
        #expect(!order.contains("secret.js") && !order.contains("Photos open"))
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
        #expect(begin(&job, (0..<100).map { Check(claim: "\($0)", script: "", kind: .new) }))
        _ = job.firstOrder()
        while job.state == .working, rounds < 1000 {
            rounds += 1
            _ = take(&job, String(repeating: "+", count: rounds) + String(repeating: "-", count: 100 - rounds))
        }
        #expect(rounds == Job.mostOrders)
    }

    @Test func survivesARestart() throws {
        var job = job(after: 1)
        job.state = .stuck("Not done: x")
        #expect(try JSONDecoder().decode(Job.self, from: JSONEncoder().encode(job)) == job)
    }
}
