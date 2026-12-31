import Foundation
import Testing
@testable import DiveCore

@Suite struct JobTests {
    private typealias Check = Job.Check

    private func plan(_ checks: [(String, String, Check.Kind)], rest: String = "", drop: [Int] = [], unchecked: [String] = []) -> JobPlan {
        JobPlan(checks: checks.map { .init(claim: $0.0, script: $0.1, kind: $0.2) }, assumed: [], unchecked: unchecked, rest: rest, drop: drop)
    }

    /// The project's own tests, two new things, and one that is kept back.
    private let gallery: [(String, String, Check.Kind)] = [
        ("The tests pass", "npm test", .keep), ("There is a gallery", "curl -f localhost/gallery", .new),
        ("It has every photo", "node photos.js", .new), ("Photos open", "node secret.js", .secret),
    ]

    private func job(after tries: Int = 0, rest: String = "") -> Job {
        var job = Job(words: "Add a gallery to my site")
        _ = take(&job, plan(gallery, rest: rest), "+---")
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
    }

    /// Checks that pass prove little. Whoever looks brings something that fails, or nothing.
    @Test func isDoneOnlyAfterSomebodyElseHasLooked() {
        var job = job()
        guard case .ask(let question, saves: true) = take(&job, "++++") else { Issue.record("nobody looked"); return }
        #expect(job.state == .planning && question.contains("Add a gallery") && question.contains("node secret.js") && question.contains("They all pass"))
        guard case .order(let order, saves: false) = take(&job, plan([("Empty albums too", "e", .new), ("It is fast", "f", .new)]), "++++-+") else {
            Issue.record("no order"); return
        }
        #expect(order.contains("Others have worked") && order.contains("Begin with this one: Empty albums too") && job.checks.count == 5)
        // One look is enough, or it would go on for ever over small things.
        #expect(take(&job, "+++++") == .end(saves: true) && job.state == .done)

        // They find nothing. What nobody can check is not said a second time.
        var other = Job(words: "Add a gallery")
        _ = take(&other, plan(gallery, unchecked: ["How it looks"]), "+---")
        guard case .ask(let next, _) = take(&other, "++++") else { Issue.record("nobody looked"); return }
        #expect(next.contains("leave it out:\n- How it looks"))
        #expect(take(&other, plan([], unchecked: ["How it looks", "The real server"]), "++++") == .end(saves: true) && other.state == .done)
        #expect(other.unchecked == ["How it looks", "The real server"])
    }

    /// A small part of a large wish must not be the end of it.
    @Test func goesOnWithTheNextPart() {
        var job = job(rest: "The shop"), parts = 0
        for rest in ["The blog", ""] {
            guard case .ask(let question, _) = take(&job, String(repeating: "+", count: job.checks.count)) else { Issue.record("it ended"); return }
            #expect(question.contains(parts == 0 ? "The shop" : "The blog"))
            parts += 1
            _ = take(&job, plan([("Part \(parts)", "", .new)], rest: rest), String(repeating: "+", count: job.checks.count) + "-")
            #expect(job.state == .working && job.orders == 1)
        }
        guard case .ask = take(&job, "++++++") else { Issue.record("nobody looked at the last part"); return }
        #expect(take(&job, plan([]), "++++++") == .end(saves: true) && job.state == .done)

        // Something is said to be missing, and nobody can say how to tell.
        var other = self.job(rest: "The shop")
        _ = take(&other, "++++")
        #expect(take(&other, plan([], rest: "The shop"), "++++") == .end(saves: true) && other.state == .stuck("Not done: The shop"))

        // Whoever only looks at a check that seems wrong says nothing about the parts.
        var third = self.job(rest: "The shop")
        _ = take(&third, "+---", WorkReport(next: "Check 2 is wrong", state: .stuck))
        _ = take(&third, plan([]), "+---")
        #expect(third.rest == "The shop" && third.state == .working)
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
        // With the better one all is well, so now somebody looks for what is missing.
        guard case .ask(let next, saves: true) = take(&job, plan([("It has every photo", "node all.js", .new)], drop: [3]), "++++") else {
            Issue.record("not taken over"); return
        }
        #expect(job.checks.map(\.script) == ["npm test", "curl -f localhost/gallery", "node secret.js", "node all.js"] && next.contains("They all pass"))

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
        guard case .ask = take(&job, "++++") else { Issue.record("it ended"); return }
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
        var job = job(after: 1, rest: "The shop")
        job.state = .stuck("Not done: x")
        #expect(try JSONDecoder().decode(Job.self, from: JSONEncoder().encode(job)) == job)
        let old = #"{"words":"x","checks":[],"assumed":[],"state":{"planning":{}},"tries":0,"orders":0}"#
        #expect(try JSONDecoder().decode(Job.self, from: Data(old.utf8)) == Job(words: "x"))
        #expect((try? JSONSerialization.jsonObject(with: Data(JobPlan.schema.utf8))) != nil)
    }

    /// The person can say more at any time, and it is planned before anybody works on it.
    @Test func takesUpWhatThePersonSaysLater() {
        var job = job()
        _ = take(&job, "++--")
        guard case .ask(let question, saves: false) = job.hear("No photos of cats") else { Issue.record("not planned"); return }
        #expect(question.hasPrefix("Add a gallery to my site\nLater they said: No photos of cats\n") && question.contains("The last of their sentences is new"))
        // One of the old ones is wrong by now, and what is new may be true already.
        guard case .order(let order, saves: false) = take(&job, plan([("There are no cats", "node cats.js", .new)], drop: [3]), "++-+") else {
            Issue.record("no order"); return
        }
        #expect(order.contains("Later they said: No photos of cats") && job.checks.map(\.claim) == ["The tests pass", "There is a gallery", "Photos open", "There are no cats"])

        // Said before there was a plan, both go into the first question.
        var early = Job(words: "Add a gallery")
        guard case .ask(let first, _) = early.hear("With captions") else { Issue.record("not planned"); return }
        #expect(first.contains("With captions") && first.contains("Before they start"))
    }

    @Test func goesOnWithNewAttempts() {
        var job = job()
        while job.state == .working { _ = take(&job, "+---") }
        guard case .order(let order, saves: false) = job.hear(nil) else { Issue.record("no order"); return }
        #expect(order.contains("Others have worked") && order.contains("Begin with this one: There is a gallery"))
        #expect(job.state == .working && job.orders == 1 && !job.checks.contains(where: \.isGivenUp))
    }
}
