import Foundation
import Synchronization
import Testing
@testable import DiveCore

/// A pretend desktop. It writes down what was done, and can fail at a chosen step.
private final class PretendDesk: Desk {
    let done = Mutex<[Step]>([])
    let trouble = Mutex<[Int: DeskError]>([:])
    let waits = Mutex(0)
    /// Whether the screen looks the same after a step.
    let isFrozen: Bool
    /// How long one step takes.
    let pace: Duration

    init(pace: Duration = .zero, isFrozen: Bool = false) { (self.pace, self.isFrozen) = (pace, isFrozen) }

    func see() async throws -> Scene {
        Scene(app: "Pretend", title: isFrozen ? "" : "\(done.withLock { $0.count })", controls: ["One", "Two"].map { Control(kind: "button", name: $0, frame: .zero) },
              picture: nil)
    }

    func carryOut(_ step: Step, in scene: Scene) async throws {
        try await Task.sleep(for: pace)
        let number = done.withLock { $0.append(step); return $0.count }
        if let error = trouble.withLock({ $0.removeValue(forKey: number) }) { throw error }
    }

    func hasReacted() async -> Bool { !isFrozen }
    func waitForPerson() async { waits.withLock { $0 += 1 } }
}

/// Answers from a script, a few letters at a time, and writes down what it was asked.
private final class ScriptedModel: DriverSource, Driver {
    let answers: Mutex<[String]>
    let asked = Mutex<[String]>([])
    /// How many answers are complete, and how many conversations are over.
    let written = Mutex(0), ended = Mutex(0)
    /// How long it thinks before each answer. The last one counts for all that follow.
    let thinking: [Duration]

    init(_ answers: String..., thinking: Duration...) {
        self.answers = Mutex(answers)
        self.thinking = thinking
    }

    var last: String { asked.withLock { $0.last ?? "" } }

    func warmUp() async {}
    func next() async throws -> any Driver { self }
    func end() { ended.withLock { $0 += 1 } }

    func look(_ message: String, picture: Data?) -> AsyncThrowingStream<String, Error> {
        let number = asked.withLock { $0.append(message); return $0.count }
        let answer = answers.withLock { $0.isEmpty ? "look" : $0.removeFirst() }
        let pause = thinking.prefix(number).last ?? .zero
        return AsyncThrowingStream { stream in
            let writing = Task { [weak self] in
                try? await Task.sleep(for: pause)
                for letter in answer where !Task.isCancelled { stream.yield(String(letter)) }
                stream.finish()
                self?.written.withLock { $0 += 1 }
            }
            stream.onTermination = { _ in writing.cancel() }
        }
    }
}

@Suite struct PilotTests {
    private let events = Events()

    private final class Events: Sendable {
        private let all = Mutex<[Pilot.Event]>([])
        func add(_ event: Pilot.Event) { all.withLock { $0.append(event) } }
        var list: [Pilot.Event] { all.withLock { $0 } }
        func wait(for event: Pilot.Event) async throws {
            for _ in 0..<2000 where !list.contains(event) { try await Task.sleep(for: .milliseconds(1)) }
            #expect(list.contains(event))
        }
    }

    private func pilot(_ desk: PretendDesk, _ model: ScriptedModel) -> Pilot {
        Pilot(desk: desk, source: model, notice: .milliseconds(20)) { [events] in events.add($0) }
    }

    @Test func looksAgainUntilItIsDone() async {
        let desk = PretendDesk(), model = ScriptedModel("click #1\ntype \"hello\"\nlook\n", "click #2\ndone Sent")
        await pilot(desk, model).run("say hello")
        #expect(desk.done.withLock { $0 } == [.click(.control(1)), .type("hello"), .click(.control(2))])
        #expect(model.asked.withLock { $0.count } == 2)
        #expect(model.asked.withLock { $0[0] }.hasSuffix("The person said: say hello"))
        #expect(model.asked.withLock { $0[1] }.hasPrefix("Carried out: click #1\nCarried out: type \"hello\"\nApp"))
        #expect(events.list.last == .finished("Sent"))
        #expect(model.ended.withLock { $0 } == 1)
    }

    @Test func learnsANameThatWasMisheard() async {
        let desk = PretendDesk(), model = ScriptedModel("look", "heard Open Paradise\nlearn Paradise\nopen Paradise\ndone Opened")
        await Pilot(desk: desk, source: model, names: ["Notes", "Superset"]) { [events] in events.add($0) }.run("open pair of dice")
        #expect(events.list.contains(.heard("Open Paradise")) && events.list.contains(.learned("Paradise")))
        #expect(desk.done.withLock { $0 } == [.open("Paradise")])
        // The names come along once.
        #expect(model.asked.withLock { $0.map { $0.contains("Names: Notes, Superset\n") } } == [true, false])
    }

    @Test func dropsTheRestOfThePlanWhenTheScreenChanged() async {
        let desk = PretendDesk(), model = ScriptedModel("click #1\nclick #2\nclick #3\n", "done Ok")
        desk.trouble.withLock { $0 = [2: .changed("Control 2 is gone.")] }
        await pilot(desk, model).run("go")
        #expect(desk.done.withLock { $0.count } == 2)
        let report = "Carried out: click #1\nNot carried out, nor anything after it: click #2\nReason: Control 2 is gone."
        #expect(model.last.hasPrefix(report))
    }

    @Test func saysWhenAClickChangedNothing() async {
        let desk = PretendDesk(isFrozen: true), model = ScriptedModel("click #1\nlook\n", "key cmd+c\nlook\n", "done Ok")
        await pilot(desk, model).run("go")
        #expect(model.asked.withLock { $0[1] }.hasPrefix("Not carried out, nor anything after it: click #1\nReason: Nothing changed"))
        // A shortcut may well do its work out of sight.
        #expect(model.last.hasPrefix("Carried out: key cmd+c"))
    }

    @Test func aDeadLinkIsNotDone() async {
        let desk = PretendDesk(isFrozen: true), model = ScriptedModel("click #1\ndone Opened it", "done That link does nothing")
        await pilot(desk, model).run("open the first one")
        #expect(model.last.contains("Nothing changed on the screen."))
        #expect(events.list.last == .finished("That link does nothing"))
    }

    @Test func takesNoOldNumbersAfterOpeningSomething() async {
        let desk = PretendDesk(), model = ScriptedModel("open Notes\nkey cmd+n\nclick #1\n", "done Ok")
        await pilot(desk, model).run("go")
        #expect(desk.done.withLock { $0.count } == 2)
        #expect(model.last.contains("Not carried out, nor anything after it: click #1"))
    }

    @Test func needsOneLookToOpenSomething() async {
        let desk = PretendDesk(), model = ScriptedModel("open Safari\ndone Here it is")
        await pilot(desk, model).run("open Safari")
        #expect(model.asked.withLock { $0.count } == 1)
        #expect(events.list.last == .finished("Here it is"))
    }

    @Test func stepsBackForThePersonAndThenGoesOn() async {
        let desk = PretendDesk(), model = ScriptedModel("click #1\nclick #2\n", "done Ok")
        desk.trouble.withLock { $0 = [1: .person] }
        await pilot(desk, model).run("go")
        #expect(desk.waits.withLock { $0 } == 1)
        #expect(events.list.contains(.steppedBack))
        #expect(model.last.hasPrefix("The person used the mouse or the keyboard."))
        #expect(events.list.last == .finished("Ok"))
    }

    @Test func aNewInstructionCutsInAtOnce() async throws {
        // Nobody waits a minute for the first answer.
        let desk = PretendDesk(), model = ScriptedModel("click #1\n", "done Ok", thinking: .seconds(60), .zero)
        let pilot = pilot(desk, model)
        let start = ContinuousClock.now
        async let work: Void = pilot.run("open the first one")
        try await events.wait(for: .looking(1))
        await pilot.hear("no, the second one")
        await work
        #expect(model.asked.withLock { $0.count } == 2)
        #expect(model.last.hasSuffix("The person said: no, the second one"))
        #expect(desk.done.withLock { $0.isEmpty })
        #expect(start.duration(to: .now) < .seconds(30))
    }

    @Test func thinksAheadButDoesNothingBeforeTheRequestIsMeant() async throws {
        let desk = PretendDesk(), model = ScriptedModel("click #1\ndone Ok")
        let pilot = pilot(desk, model)
        async let work: Void = pilot.run("click the first one", isMeant: false)
        for _ in 0..<2000 where model.written.withLock({ $0 }) == 0 { try await Task.sleep(for: .milliseconds(1)) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(desk.done.withLock { $0.isEmpty } && events.list == [.looking(1)])

        await pilot.confirm()
        await work
        // The answer was there already, so nothing is asked again.
        #expect(events.list.last == .finished("Ok") && model.asked.withLock { $0.count } == 1)
    }

    @Test func aGuessIsCorrectedInTheSameConversation() async throws {
        let desk = PretendDesk(), model = ScriptedModel("click #1\ndone One", "click #2\ndone Two")
        let pilot = pilot(desk, model)
        async let work: Void = pilot.run("click the first", isMeant: false)
        try await Task.sleep(for: .milliseconds(60))
        await pilot.hear("click the first of the second row")
        await pilot.confirm()
        await work
        #expect(desk.done.withLock { $0 } == [.click(.control(2))])
        #expect(model.last.hasSuffix("The person said: click the first of the second row"))
        #expect(events.list.last == .finished("Two"))
        #expect(model.ended.withLock { $0 } == 1)
    }

    @Test func waitsWhenThePersonGoesOnAfterAll() async throws {
        let desk = PretendDesk(), model = ScriptedModel("click #1\ndone One", "click #2\ndone Two", thinking: .milliseconds(60))
        let pilot = pilot(desk, model)
        async let work: Void = pilot.run("open the comments")
        try await Task.sleep(for: .milliseconds(20))
        await pilot.hold()
        try await Task.sleep(for: .milliseconds(120))
        #expect(desk.done.withLock { $0.isEmpty })
        await pilot.hear("open the comments of the second story")
        await pilot.confirm()
        await work
        #expect(desk.done.withLock { $0 } == [.click(.control(2))] && events.list.last == .finished("Two"))
    }

    @Test func aWrongGuessLeavesNoTrace() async throws {
        let desk = PretendDesk(), model = ScriptedModel("click #1\ndone Ok")
        let pilot = pilot(desk, model)
        let work = Task { await pilot.run("click the", isMeant: false) }
        try await Task.sleep(for: .milliseconds(30))
        work.cancel()
        await work.value
        #expect(desk.done.withLock { $0.isEmpty } && events.list == [.looking(1)])
        #expect(model.ended.withLock { $0 } == 1)
    }

    @Test func talkInTheRoomDoesNotEndTheWork() async {
        let desk = PretendDesk(), model = ScriptedModel("click #1\nlook\n", "ignore", "click #2\ndone Ok")
        await pilot(desk, model).run("go")
        #expect(desk.done.withLock { $0.count } == 2)
        #expect(events.list.last == .finished("Ok"))

        let deaf = ScriptedModel("ignore")
        await pilot(desk, deaf).run("so I told her")
        #expect(events.list.last == .ignored)
    }

    @Test func smallTalkWithAPauseInItIsIgnoredAtOnce() async throws {
        let desk = PretendDesk(), model = ScriptedModel("ignore", "ignore", "click #1\ndone Ok")
        let pilot = pilot(desk, model)
        async let work: Void = pilot.run("so I told her", isMeant: false)
        try await Task.sleep(for: .milliseconds(40))
        await pilot.hear("so I told her the exam got moved")
        await pilot.confirm()
        await work
        #expect(events.list.last == .ignored)
        #expect(model.asked.withLock { $0.count } == 2 && desk.done.withLock { $0.isEmpty })
    }

    /// Said to somebody else while the model still thinks about the request.
    @Test func talkBeforeTheFirstStepDoesNotEndTheWork() async throws {
        let desk = PretendDesk(), model = ScriptedModel("click #1\ndone Ok", "ignore", "click #2\ndone Ok", thinking: .milliseconds(100))
        let pilot = pilot(desk, model)
        async let work: Void = pilot.run("open the second one")
        try await events.wait(for: .looking(1))
        await pilot.hear("yeah I already ate, thanks")
        await work
        #expect(desk.done.withLock { $0 } == [.click(.control(2))])
        #expect(events.list.last == .finished("Ok"))
    }

    @Test func aQuestionStandsUntilItIsAnswered() async throws {
        let desk = PretendDesk(), model = ScriptedModel("ask Which Sam?", "ignore", "click #2\ndone Ok")
        let pilot = pilot(desk, model)
        async let work: Void = pilot.run("text Sam")
        try await events.wait(for: .asking("Which Sam?"))
        await pilot.hear("dinner is ready")
        for _ in 0..<500 where model.asked.withLock({ $0.count }) < 2 { try await Task.sleep(for: .milliseconds(1)) }
        try await Task.sleep(for: .milliseconds(20))
        #expect(events.list.filter { $0 == .asking("Which Sam?") }.count == 2)
        await pilot.hear("Ortiz")
        await work
        #expect(desk.done.withLock { $0 } == [.click(.control(2))] && events.list.last == .finished("Ok"))
    }

    @Test func waitsForAnAnswer() async throws {
        let desk = PretendDesk(), model = ScriptedModel("ask Sam Lee or Sam Ortiz?\nclick #9\n", "done Ok")
        let pilot = pilot(desk, model)
        async let work: Void = pilot.run("text Sam")
        try await events.wait(for: .asking("Sam Lee or Sam Ortiz?"))
        await pilot.hear("Ortiz")
        await work
        #expect(model.last.hasSuffix("The person said: Ortiz"))
        #expect(desk.done.withLock { $0.isEmpty })
    }

    @Test(arguments: [0, 1, 2]) func stoppingEndsEverything(moment: Int) async throws {
        let desk = PretendDesk(pace: .milliseconds(30))
        let model = ScriptedModel(moment == 2 ? "ask Which?\n" : "click #1\nclick #2\nclick #3\n", thinking: .milliseconds(30))
        let pilot = pilot(desk, model)
        let work = Task { await pilot.run("go") }
        try await events.wait(for: [.looking(1), .doing("Clicking One", careful: false), .asking("Which?")][moment])
        work.cancel()
        await work.value
        let done = desk.done.withLock { $0.count }
        try await Task.sleep(for: .milliseconds(80))
        #expect(desk.done.withLock { $0.count } == done)
        #expect(done <= 1)
        #expect(model.ended.withLock { $0 } == 1)
    }

    @Test func showsACarefulStepFirst() async {
        let desk = PretendDesk(), model = ScriptedModel("careful\nclick #1\nclick #2\ndone Sent")
        await pilot(desk, model).run("send it")
        #expect(events.list.contains(.doing("Clicking One", careful: true)))
        #expect(events.list.contains(.doing("Clicking Two", careful: false)))
    }

    @Test func givesUpWhenNothingHappens() async {
        let desk = PretendDesk(), model = ScriptedModel("look", "look", "nonsense", "look", "look")
        await pilot(desk, model).run("go")
        #expect(events.list.last == .failed("I am not getting any further."))
        #expect(model.asked.withLock { $0.count } == 4)
    }
}
