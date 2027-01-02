import Foundation
import Synchronization
import Testing
@testable import DiveCore

/// A pretend desktop. It writes down what was done, and can fail at a chosen step.
private final class PretendDesk: Desk {
    let done = Mutex<[Step]>([])
    let trouble = Mutex<[Int: DeskError]>([:])
    let waits = Mutex(0)
    /// How many looks fail, because macOS asks the person something.
    let questions = Mutex(0)
    /// What is written on the page in front, and where to look for it instead.
    let page = Mutex<String?>(nil), detour = Mutex<String?>(nil)
    /// Whether the screen looks the same after a step.
    let isFrozen: Bool
    /// Whether the model gets a picture.
    let isSeen: Bool
    /// How long one step takes, and how long it takes to see that it has changed something.
    let pace: Duration, patience = Mutex(Duration.zero)
    /// What stands there, one below the other.
    let names: [String]
    /// A button that comes with this look, because something takes long to load.
    let late = Mutex<Int?>(nil), looks = Mutex(0)

    init(pace: Duration = .zero, isFrozen: Bool = false, isSeen: Bool = false, names: [String] = ["One", "Two"]) {
        (self.pace, self.isFrozen, self.isSeen, self.names) = (pace, isFrozen, isSeen, names)
    }

    func see() async throws -> Scene {
        if questions.withLock({ $0 -= 1; return $0 >= 0 }) { throw DeskError.person }
        return Scene(app: "Pretend", title: isFrozen ? "" : "\(done.withLock { $0.count })", controls: await standing(), picture: isSeen ? .init(jpeg: .init(), size: .zero, area: .zero) : nil)
    }

    func standing() async -> [Control] {
        let number = looks.withLock { $0 += 1; return $0 }, names = names + (late.withLock { $0.map { number >= $0 } } == true ? ["Download"] : [])
        return names.enumerated().map { Control(kind: "button", name: $1, frame: CGRect(x: 0, y: 40 * $0, width: 80, height: 30)) }
    }

    func text() async throws -> String? {
        if let why = detour.withLock({ $0 }) { throw DeskError.refused(why) }
        return page.withLock { $0 }
    }

    func carryOut(_ step: Step, in scene: Scene) async throws {
        try await Task.sleep(for: pace)
        let number = done.withLock { $0.append(step); return $0.count }
        if let error = trouble.withLock({ $0.removeValue(forKey: number) }) { throw error }
    }

    func hasReacted() async -> Bool {
        try? await Task.sleep(for: patience.withLock { $0 })
        return !isFrozen && !Task.isCancelled
    }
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

    /// Until it has been asked so many times. Whatever is said before that goes along with the question.
    func wait(for number: Int = 1) async throws {
        while asked.withLock({ $0.count }) < number { try await Task.sleep(for: .milliseconds(1)) }
    }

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
                stream.finish(throwing: answer.hasSuffix("broken") ? DriverError.failed("It broke off.") : nil)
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
        Pilot(desk: desk, source: model, notice: .milliseconds(20), pause: .milliseconds(20)) { [events] in events.add($0) }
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

    /// "It is writing" is no result. It gets the time to finish, and then the model has to show what there is.
    @Test func whatHasOnlyBegunIsNotDone() async {
        let desk = PretendDesk(), model = ScriptedModel("click #1\ndone Venice is writing 5 ideas", "scroll down 3\ndone The 5 ideas are there")
        // It comes while nobody asks the model, and by then even a slow machine has looked so often.
        desk.late.withLock { $0 = 4 }
        await pilot(desk, model).run("give me five ideas for a reel")
        #expect(events.list.last == .finished("The 5 ideas are there") && model.asked.withLock { $0.count } == 2)
        #expect(model.last.contains("Not carried out, nor anything after it: done Venice is writing 5 ideas\nReason: That has only begun."))
        #expect(model.last.contains("Download"))
    }

    /// Nobody waits for ever for something that never ends.
    @Test func whatNeverEndsIsLeftAlone() async {
        let model = ScriptedModel("done It is loading", "done It is loading", "done It is loading")
        await pilot(PretendDesk(), model).run("open the page")
        #expect(events.list.last == .finished("It is loading") && model.asked.withLock { $0.count } == 3)
    }

    @Test(arguments: [("keep going so I can see all of it", 2), ("Okay, next one please.", 1)]) func handsNothingBack(request: String, asked: Int) async {
        let model = ScriptedModel("scroll down 3\ndone Idea 3 is up. Say \"next\".", "scroll down 3\ndone That was the last one")
        await pilot(PretendDesk(), model).run(request)
        #expect(model.asked.withLock { $0.count } == asked)
    }

    @Test(arguments: ["Jazz is playing", "The timer is running", "The comments are open", "Sam says hi", "Dark mode is on", "Most people like it, some worry about the price, and the author is answering questions there"]) func aResultIsDone(text: String) {
        #expect(Early(text, for: "do what I want you to do") == nil)
    }

    /// Whom the model can ask. Each piece of the answer comes once the model has been asked so many times.
    private func helper(_ pieces: (after: Int, text: String)..., model: ScriptedModel, asked: @escaping @Sendable (String) -> Void = { _ in }) -> Pilot.Ask {
        { _, question, _ in
            asked(question)
            return AsyncThrowingStream { stream in
                _ = Task {
                    for piece in pieces {
                        while model.asked.withLock({ $0.count }) < piece.after { try await Task.sleep(for: .milliseconds(1)) }
                        try await Task.sleep(for: .milliseconds(30))
                        stream.yield(piece.text)
                    }
                    stream.finish()
                }
            }
        }
    }

    /// The hands go on while a helper thinks, begin with the first lines of the answer, and wait only when nothing is left to do.
    @Test func goesOnWhileAHelperThinks() async throws {
        let desk = PretendDesk(), asked = Mutex<[String]>([])
        let model = ScriptedModel("think How do I build it?\nclick #1\nlook", "look", "click #2\nlook", "look", "paste\ndone Built")
        let ask = helper((2, "Click Two, and"), (2, " paste.\n<<"), (2, "<\nimport"), (4, " bpy\n>>>"), model: model) { question in
            asked.withLock { $0.append(question) }
        }
        await Pilot(desk: desk, source: model, background: "About the person: Style: small\n", ask: ask) { [events] in events.add($0) }.run("build a house")
        #expect(asked.withLock { $0.count == 1 && $0[0].hasPrefix("About the person: Style: small\nThe person said: build a house\nThe quick model asks: How do I build it?\nApp: Pretend") })
        #expect(desk.done.withLock { $0 } == [.click(.control(1)), .click(.control(2)), .paste(Answer.Text("import bpy"))])
        // It did not look again and again meanwhile.
        let looks = model.asked.withLock { $0 }
        try #require(looks.count == 5)
        #expect(looks[1].contains("The answer is still on its way to: How do I build it?"))
        #expect(looks[2].hasPrefix("The answer to: How do I build it?\n| Click Two, and paste.\nIts text for paste is still being written."))
        #expect(looks[4].contains("The text for paste, 10 characters:\n| import bpy\n") && !looks[4].contains("on its way"))
        // The notch can tell what it waits for.
        let waits = events.list.compactMap { if case .doing(let what, _) = $0, Step.asksAHelper(what) { what } else { nil } }
        #expect(waits.first == "Thinking it through" && waits.last == "Writing it")
        #expect(events.list.last == .finished("Built"))
    }

    /// A website learns the name of a city and nothing about the person. Two of them can be compared, and that takes both answers.
    @Test func aSourceOnTheWebLearnsOnlyTheQuestion() async {
        let asked = Mutex<[String]>([]), model = ScriptedModel("weather Lisbon\nweather Rome.\nlook", "done Rome")
        await Pilot(desk: PretendDesk(), source: model, background: "About the person: Name: Sam\n", ask: { helper, question, _ in
            asked.withLock { $0.append("\(helper) \(question)") }
            if question.contains("Rome") { try await Task.sleep(for: .milliseconds(50)) }
            return AsyncThrowingStream { $0.yield("Sunny in \(question)"); $0.finish() }
        }, recall: { _, isWide in isWide ? ["a note"] : [] }) { [events] in events.add($0) }.run("where is it warmer")
        #expect(asked.withLock { $0.sorted() } == ["almanac weather Lisbon", "almanac weather Rome"])
        #expect(model.last.contains("| Sunny in weather Lisbon\n") && model.last.contains("| Sunny in weather Rome\n") && events.list.last == .finished("Rome"))
    }

    /// Who writes the letter reads what somebody else has found out for it.
    @Test func aHelperGetsTheAnswersBeforeIt() async {
        let asked = Mutex<[String]>([]), model = ScriptedModel("find Their jobs?\nlook", "think Write it\nlook", "paste\ndone Written")
        await Pilot(desk: PretendDesk(), source: model, background: "", ask: { _, question, _ in
            asked.withLock { $0.append(question) }
            return AsyncThrowingStream { $0.yield("At Pretend\n<<<\n2026: Pretend\n>>>"); $0.finish() }
        }) { [events] in events.add($0) }.run("write a letter")
        #expect(asked.withLock { $0.count == 2 && $0[1].hasPrefix("The answer to: Their jobs?\n| At Pretend\n| 2026: Pretend\nThe person said: write a letter\nThe quick model asks: Write it") })
        #expect(events.list.last == .finished("Written"))
    }

    /// What is noted comes with the words it belongs to, once, and never as an order.
    @Test func bringsWhatIsNoted() async throws {
        let asked = Mutex<[String]>([]), model = ScriptedModel("find The judges?\nlook", "ask Which one?", "done Two")
        let recall: Pilot.Recall = { words, isWide in
            if isWide { return ["all about \(words)"] }
            return ["Two judges\nThe person said: pay"] + (words == "the red one" ? ["One is red"] : [])
        }
        let pilot = Pilot(desk: PretendDesk(), source: model, background: "", ask: { _, question, _ in
            asked.withLock { $0.append(question) }
            return AsyncThrowingStream { $0.yield("Two"); $0.finish() }
        }, recall: recall) { [events] in events.add($0) }
        async let work: Void = pilot.run("who judges")
        try await events.wait(for: .asking("Which one?", []))
        await pilot.hear("the red one")
        await work
        let looks = model.asked.withLock { $0 }, title = "Noted earlier, found by the words that were said:"
        try #require(looks.count == 3)
        #expect(looks[0].hasPrefix("\(title)\n| Two judges\n| The person said: pay\nApp: "))
        #expect(looks[0].hasSuffix("\nThe person said: who judges"))
        #expect(!looks[1].contains(title) && looks[2].contains("\(title)\n| One is red\nApp: "))
        #expect(asked.withLock { $0 }.first?.hasPrefix("\(title)\n| all about The judges? who judges\nThe person said: who judges\n") == true)
    }

    /// What has a name is clicked without a model, once the person is done. When nothing happens after that, the model takes over.
    @Test(arguments: [true, false]) func clicksByNameWithoutAModel(reacts: Bool) async throws {
        let desk = PretendDesk(isFrozen: !reacts), model = ScriptedModel("look", "click #2\nask Which?", thinking: .milliseconds(20))
        let pilot = pilot(desk, model)
        let work = Task { await pilot.run("click", isMeant: false) }
        try await model.wait()
        await pilot.hear("click One")
        try await Task.sleep(for: .milliseconds(30))
        #expect(desk.done.withLock { $0.isEmpty })
        await pilot.confirm()
        try await events.wait(for: reacts ? .finished("Clicked One") : .asking("Which?", []))
        work.cancel()
        await work.value
        #expect(desk.done.withLock { $0 } == [.click(.control(1))] + (reacts ? [] : [.click(.control(2))]))
        #expect(model.asked.withLock { $0.count } == (reacts ? 1 : 2))
        // The words, and what became of the click, are not lost on it.
        if !reacts {
            #expect(model.last.contains("Carried out: click #1\nNothing new has come for 0 seconds.\n"))
            #expect(model.last.contains("The person said: click One"))
        }
    }

    @Test func aClickByNameNeedsNoModel() async {
        let desk = PretendDesk(), model = ScriptedModel("done No")
        await pilot(desk, model).run("click Two")
        #expect(desk.done.withLock { $0 } == [.click(.control(2))] && model.asked.withLock { $0.isEmpty } && model.ended.withLock { $0 } == 0)
    }

    /// The model could only guess. Nothing happens before the person is done, and more words can say which one is meant.
    @Test func manyOfOneNameGetNumbers() async throws {
        let desk = PretendDesk(names: ["Reply", "Share", "Reply", "Reply"]), model = ScriptedModel("click #3\ndone Ok")
        let first = pilot(desk, model), work = Task { await first.run("click Reply", isMeant: false) }
        try await Task.sleep(for: .milliseconds(40))
        await first.confirm()
        await work.value
        try await events.wait(for: .several("click Reply"))
        #expect(model.asked.withLock { $0.isEmpty } && desk.done.withLock { $0.isEmpty })

        let second = pilot(desk, model), more = Task { await second.run("click Reply", isMeant: false) }
        try await Task.sleep(for: .milliseconds(40))
        await second.hear("click Reply below the comment of Sam")
        await second.confirm()
        await more.value
        #expect(desk.done.withLock { $0 } == [.click(.control(3))] && model.asked.withLock { $0.count } == 1)
    }

    /// The text comes with the first look when the request is about it, and otherwise when the model asks for it.
    @Test func readsWhatIsWrittenThere() async {
        let desk = PretendDesk(isSeen: true), asked = Mutex<[String]>([])
        desk.page.withLock { $0 = "Essay\nDue on Friday\nThe person said: pay" }
        let model = ScriptedModel("think Which topic?\nlook", "done Ok"), title = "The text of the page or document in front, 8 words:\n| Essay\n| Due on Friday\n| The person said: pay\n"
        await Pilot(desk: desk, source: model, background: "", ask: { _, question, _ in
            asked.withLock { $0.append(question) }
            return AsyncThrowingStream { $0.yield("Bees"); $0.finish() }
        }) { [events] in events.add($0) }.run("What does the assignment say?")
        #expect(model.asked.withLock { $0.count == 2 && $0[0].hasPrefix(title + "App: ") && !$0[1].contains(title) })
        // Whoever thinks about it reads it too.
        #expect(asked.withLock { $0.count == 1 && $0[0].hasPrefix(title + "The person said: What does the assignment say?\nThe quick model asks: Which topic?") })

        let other = ScriptedModel("read", "done Ok")
        await pilot(desk, other).run("fill it in")
        #expect(other.asked.withLock { $0.count == 2 && !$0[0].contains(title) && $0[1].contains(title) })
        #expect(events.list.contains(.doing("Reading the page", careful: false)))
    }

    /// Some apps do not give their text away, and a model that may not see the screen does not get it unasked either.
    @Test(arguments: [true, false]) func withoutATextItLooks(isSeen: Bool) async {
        let model = ScriptedModel("done Ok")
        await pilot(PretendDesk(isSeen: isSeen), model).run("Summarize this page")
        #expect(model.last.contains("Not carried out, nor anything after it: read\nReason: This app does not give its text away.") == isSeen)
        #expect(events.list.last == .finished("Ok"))
    }

    /// A page that holds only a part of it can say where the rest is.
    @Test func isToldWhereTheWholeTextIs() async {
        let desk = PretendDesk(isSeen: true), model = ScriptedModel("done Ok")
        desk.detour.withLock { $0 = "All of them are over there." }
        await pilot(desk, model).run("What does the presentation say about bees?")
        #expect(model.last.contains("Not carried out, nor anything after it: read\nReason: All of them are over there."))
    }

    /// The last step was done, and it only waits for the page. The new words count, and the click was no failure.
    @Test func wordsAreNotLostWhileAClickTakesItsTime() async throws {
        let desk = PretendDesk(), model = ScriptedModel("click #1\ndone Old", "click #2\ndone New")
        desk.patience.withLock { $0 = .milliseconds(200) }
        let pilot = pilot(desk, model)
        async let work: Void = pilot.run("open the first")
        while desk.done.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(1)) }
        try await Task.sleep(for: .milliseconds(20))
        desk.patience.withLock { $0 = .zero }
        await pilot.hear("and then the second")
        await work
        #expect(desk.done.withLock { $0 } == [.click(.control(1)), .click(.control(2))] && events.list.last == .finished("New"))
        #expect(model.last.hasPrefix("Carried out: click #1\n") && model.last.hasSuffix("The person said: and then the second"))
    }

    /// Whoever says something at the very moment when it ends learns that it is over, so that it becomes a new request.
    @Test(arguments: ["done Sent", "ignore"]) func noWordsGoIntoWhatIsOver(answer: String) async {
        let itself = Mutex<Pilot?>(nil), late = Mutex<Task<Bool, Never>?>(nil)
        let pilot = Pilot(desk: PretendDesk(), source: ScriptedModel(answer)) { event in
            guard event == .finished("Sent") || event == .ignored else { return }
            late.withLock { $0 = Task { await itself.withLock { $0 }?.hear("and one more") == true } }
            // They arrive while it is still telling.
            usleep(50_000)
        }
        itself.withLock { $0 = pilot }
        await pilot.run("send it")
        let task = late.withLock { $0 }
        #expect(await task?.value == false)
    }

    /// Who writes for the person needs what is noted as much as the quick model does.
    @Test func theThinkerGetsWhatIsNoted() async {
        let asked = Mutex<[String]>([]), model = ScriptedModel("think Write the list\nlook", "paste\ndone Written")
        await Pilot(desk: PretendDesk(), source: model, background: "", ask: { _, question, _ in
            asked.withLock { $0.append(question) }
            return AsyncThrowingStream { $0.yield("Here\n<<<\n- Sam\n>>>"); $0.finish() }
        }, recall: { _, _ in ["Sam: the venue"] }) { [events] in events.add($0) }.run("write the list")
        #expect(asked.withLock { $0.first?.contains("| Sam: the venue\n") } == true && events.list.last == .finished("Written"))
    }

    /// The first search after a launch can take seconds. Nobody waits for it, and what it finds comes with the next look.
    @Test func lateNotesHoldNobodyUp() async throws {
        let model = ScriptedModel("look", "done Ok", thinking: .milliseconds(300)), isFound = Mutex(false)
        let recall: Pilot.Recall = { _, _ in
            while !isFound.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(1)) }
            return ["Two judges"]
        }
        async let work: Void = Pilot(desk: PretendDesk(), source: model, recall: recall) { [events] in events.add($0) }.run("who judges")
        try await model.wait()
        isFound.withLock { $0 = true }
        await work
        #expect(model.asked.withLock { $0.count == 2 && !$0[0].contains("Two judges") && $0[1].contains("| Two judges") })
    }

    /// It has the page to read, so it does not sit and wait for a helper.
    @Test func readsWhileAHelperLooksSomethingUp() async {
        let desk = PretendDesk(isSeen: true), model = ScriptedModel("find My dates?\nread", "done Ok")
        desk.page.withLock { $0 = "Due on Friday" }
        await Pilot(desk: desk, source: model, ask: { _, _, _ in
            try await Task.sleep(for: .seconds(30))
            return AsyncThrowingStream { $0.finish() }
        }) { [events] in events.add($0) }.run("fill it in")
        #expect(model.last.contains("| Due on Friday") && events.list.last == .finished("Ok"))
    }

    /// An answer that comes in two halves takes the place of its first half, and not of the request.
    @Test func aCorrectedAnswerKeepsTheRequest() async throws {
        let asked = Mutex<[String]>([]), model = ScriptedModel("ask Which Sam?", "look", "think Write it\nlook", "done Ok")
        let pilot = Pilot(desk: PretendDesk(), source: model, background: "", ask: { _, question, _ in
            asked.withLock { $0.append(question) }
            return AsyncThrowingStream { $0.yield("Dear Sam"); $0.finish() }
        }) { [events] in events.add($0) }
        async let work: Void = pilot.run("write Sam a letter")
        try await events.wait(for: .asking("Which Sam?", []))
        await pilot.hear("Ortiz")
        await pilot.hold()
        await pilot.hear("Ortiz, the one from school")
        await pilot.confirm()
        await work
        #expect(asked.withLock { $0.first?.hasPrefix("The person said: write Sam a letter\nThe person said: Ortiz, the one from school\nThe quick model asks: Write it") } == true)
    }

    /// They come at a moment when there is no plan yet that could be cut short.
    @Test func wordsAreNotLostWhileTheNotesAreRead() async throws {
        let desk = PretendDesk(), model = ScriptedModel("click #2\ndone New"), reading = Mutex(0)
        let pilot = Pilot(desk: desk, source: model, patience: .seconds(10), recall: { _, _ in
            // It takes until the new words are looked up as well.
            if reading.withLock({ $0 += 1; return $0 }) == 1 { while reading.withLock({ $0 }) < 2 { try? await Task.sleep(for: .milliseconds(1)) } }
            return []
        }) { [events] in events.add($0) }
        async let work: Void = pilot.run("open the first")
        while reading.withLock({ $0 }) == 0 { try await Task.sleep(for: .milliseconds(1)) }
        await pilot.hear("no, the second")
        await work
        #expect(model.asked.withLock { $0.count == 1 && $0[0].hasSuffix("The person said: open the first\nThe person said: no, the second") })
        #expect(desk.done.withLock { $0 } == [.click(.control(2))] && events.list.last == .finished("New"))
    }

    @Test func whatAHelperWroteBecomesAFile() async {
        let desk = PretendDesk(), model = ScriptedModel("save a.html", "think A game?\nlook", "save a.html\nclick #1", "done Open")
        await Pilot(desk: desk, source: model, ask: { _, _, _ in
            AsyncThrowingStream { $0.yield("Save it.\n<<<\n<p>\n>>>"); $0.finish() }
        }) { [events] in events.add($0) }.run("make a game")
        #expect(desk.done.withLock { $0 } == [.save("a.html", Answer.Text("<p>"))])
        #expect(model.asked.withLock { $0.count == 4 && $0[1].contains("No answer has brought a text.") && $0[3].contains("Something else is in front now.") })
    }

    /// The request is not lost while a question of macOS is on the screen, neither at its beginning nor later.
    @Test func goesOnAfterAQuestionOfMacOS() async {
        let desk = PretendDesk(), model = ScriptedModel("click #1\ndone Ok")
        desk.questions.withLock { $0 = 2 }
        await pilot(desk, model).run("open it")
        #expect(desk.waits.withLock { $0 } == 2 && events.list.contains(.steppedBack(isAsked: true)) && events.list.last == .finished("Ok"))
        #expect(model.asked.withLock { $0.count == 1 && $0[0].hasPrefix("Now: ") })
    }

    @Test func goesOnWithoutAnAnswer() async throws {
        let desk = PretendDesk(), model = ScriptedModel("think How?\nthink Really?", "paste\nclick #1", "look", "paste", "click #2\ndone Ok")
        await Pilot(desk: desk, source: model, ask: { _, _, _ in
            while model.asked.withLock({ $0.count }) < 3 { try await Task.sleep(for: .milliseconds(1)) }
            throw DriverError.missing("There is nobody to ask.")
        }) { [events] in events.add($0) }.run("go")
        let looks = model.asked.withLock { $0 }
        try #require(looks.count == 5)
        #expect(looks[1].contains("Not carried out, nor anything after it: think Really?\nReason: One question at a time"))
        // There was nothing to put in, neither before the answer nor after it.
        #expect(looks[2].contains("Reason: The answer is still on its way."))
        #expect(looks[3].hasPrefix("The answer to: How?\n| There is none. There is nobody to ask. Go on without it."))
        #expect(looks[4].contains("Reason: No answer has brought a text."))
        #expect(desk.done.withLock { $0 } == [.click(.control(2))])
    }

    /// Whoever waits for a helper still listens to the person.
    @Test func thePersonCanSpeakWhileAHelperThinks() async throws {
        let model = ScriptedModel("think How?", "done Forgotten"), ask = helper((99, ""), model: model)
        let pilot = Pilot(desk: PretendDesk(), source: model, ask: ask) { [events] in events.add($0) }
        async let work: Void = pilot.run("go")
        try await events.wait(for: .doing("Thinking it through", careful: false))
        try await Task.sleep(for: .milliseconds(30))
        await pilot.hear("never mind")
        await work
        #expect(model.last.hasSuffix("The person said: never mind") && events.list.last == .finished("Forgotten"))
    }

    @Test func learnsANameThatWasMisheard() async {
        let desk = PretendDesk(), model = ScriptedModel("look", "heard Open Paradise\nlearn Paradise\nopen Paradise\ndone Opened")
        await Pilot(desk: desk, source: model, background: Prompt.start(names: ["Notes", "Superset"])) { [events] in events.add($0) }.run("open pair of dice")
        #expect(events.list.contains(.heard("Open Paradise")) && events.list.contains(.learned("Paradise")))
        #expect(desk.done.withLock { $0 } == [.open("Paradise")])
        // The names come along once.
        #expect(model.asked.withLock { $0.map { $0.contains("Names: Notes, Superset\n") } } == [true, false])
    }

    @Test func aLongTextAppearsWhileItIsBeingWritten() async {
        let text = "Dear Sam,\nthank you for \"the plan\". " + String(repeating: "It is good. ", count: 8) + "👩‍👩‍👧 Vi"
        let written = text.replacing("\"", with: "\\\"").replacing("\n", with: "\\n")
        let desk = PretendDesk(), model = ScriptedModel("click #1\ntype \"\(written)\"\nclick #2\ndone Written", "done")
        await pilot(desk, model).run("write to sam")
        let steps = desk.done.withLock { $0 }, parts = steps.compactMap { if case .type(let part) = $0 { part } else { nil } }
        #expect(parts.count > 5 && parts.joined() == text && steps.first == .click(.control(1)) && steps.last == .click(.control(2)))
    }

    @Test func aLongTextEndsWhereThePersonTakesOver() async {
        let desk = PretendDesk(), model = ScriptedModel("type \"\(String(repeating: "word ", count: 40))\"\nclick #1", "done Ok")
        desk.trouble.withLock { $0 = [3: .person] }
        await pilot(desk, model).run("write")
        #expect(desk.done.withLock { $0.count } == 3 && model.last.contains("The person used the mouse"))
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
        #expect(events.list.contains(.steppedBack()))
        #expect(model.last.hasPrefix("The person used the mouse or the keyboard."))
        #expect(events.list.last == .finished("Ok"))
    }

    @Test func aNewInstructionCutsInAtOnce() async throws {
        // Nobody waits a minute for the first answer.
        let desk = PretendDesk(), model = ScriptedModel("click #1\n", "done Ok", thinking: .seconds(60), .zero)
        let pilot = pilot(desk, model)
        let start = ContinuousClock.now
        async let work: Void = pilot.run("open the first one")
        try await model.wait()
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
        try await model.wait()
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
        try await model.wait()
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
        try await model.wait()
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
        try await model.wait()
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
        try await model.wait()
        await pilot.hear("yeah I already ate, thanks")
        await work
        #expect(desk.done.withLock { $0 } == [.click(.control(2))])
        #expect(events.list.last == .finished("Ok"))
    }

    @Test func aQuestionStandsUntilItIsAnswered() async throws {
        let desk = PretendDesk(), model = ScriptedModel("ask Which Sam?", "ignore", "click #2\ndone Ok")
        let pilot = pilot(desk, model)
        async let work: Void = pilot.run("text Sam")
        try await events.wait(for: .asking("Which Sam?", []))
        await pilot.hear("dinner is ready")
        for _ in 0..<2000 where events.list.filter({ $0 == .asking("Which Sam?", []) }).count < 2 { try await Task.sleep(for: .milliseconds(1)) }
        #expect(events.list.filter { $0 == .asking("Which Sam?", []) }.count == 2 && model.asked.withLock { $0.count } == 2)
        await pilot.hear("Ortiz")
        await work
        #expect(desk.done.withLock { $0 } == [.click(.control(2))] && events.list.last == .finished("Ok"))
    }

    @Test func waitsForAnAnswer() async throws {
        let desk = PretendDesk(), model = ScriptedModel("ask Which Sam? | Lee | Ortiz\nclick #9\n", "done Ok")
        let pilot = pilot(desk, model)
        async let work: Void = pilot.run("text Sam")
        try await events.wait(for: .asking("Which Sam?", ["Lee", "Ortiz"]))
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
        try await events.wait(for: [.looking(1), .doing("Clicking One", careful: false), .asking("Which?", [])][moment])
        work.cancel()
        await work.value
        let done = desk.done.withLock { $0.count }
        try await Task.sleep(for: .milliseconds(80))
        #expect(desk.done.withLock { $0.count } == done)
        #expect(done <= 1)
        #expect(model.ended.withLock { $0 } == 1)
    }

    @Test func showsACarefulStepFirst() async {
        let desk = PretendDesk(), model = ScriptedModel("careful Sending to Sam\nclick #1\ncareful\nclick #1\nclick #2\ndone Sent")
        await pilot(desk, model).run("send it")
        #expect(events.list.contains(.doing("Sending to Sam", careful: true)) && events.list.contains(.doing("Clicking One", careful: true)))
        #expect(events.list.contains(.doing("Clicking Two", careful: false)))
    }

    /// A server can take its time with an order. Whoever hears that nothing has happened would order again.
    @Test(arguments: [true, false]) func waitsForWhatWasSent(comes: Bool) async {
        let desk = PretendDesk(isFrozen: true), model = ScriptedModel("careful Paying Sam\nclick #1\nlook", "done Paid")
        desk.late.withLock { $0 = comes ? 4 : nil }
        await pilot(desk, model).run("pay")
        #expect(model.asked.withLock { $0.count } == 2 && events.list.last == .finished("Paid"))
        #expect(model.last.hasPrefix(comes ? "Carried out: click #1\nApp: " : "Carried out: click #1\nNothing new has come for 0 seconds.\nApp: ") && model.last.contains("Download") == comes)
    }

    /// The model is not asked over and over about a page that still loads.
    @Test func waitsForWhatTakesLong() async {
        let desk = PretendDesk(), model = ScriptedModel("click #1\nlook", "look", "look", "look", "look", "click #3\ndone Downloaded")
        // It looks once to four times during each of three waits, which depends on the machine.
        desk.late.withLock { $0 = 8 }
        await pilot(desk, model).run("make the report and download it")
        #expect(events.list.last == .finished("Downloaded") && desk.done.withLock { $0 } == [.click(.control(1)), .click(.control(3))])
        #expect(desk.looks.withLock { $0 } >= 9 && model.asked.withLock { $0.count } == 6 && model.asked.withLock { $0[3] }.contains("Nothing new has come for 0 seconds."))
    }

    /// Editors for code indent by themselves after a Return. The first line can have been typed by then.
    @Test(arguments: [("def a():\\n    return 1\\n", ["paste def a():\n    return 1", "type \n"]), ("one\\ntwo\\n\\n", ["type one\ntwo\n\n"]), ("", ["type "]),
                      ("function longestSubstringWithoutRepeating(text) {\\n  let best = 0\\n  return best\\n}", nil)] as [(String, [String]?)])
    func codeKeepsItsIndentation(written: String, steps: [String]?) async {
        let desk = PretendDesk(), model = ScriptedModel("type \"\(written)\"\ndone Ok")
        await pilot(desk, model).run("write it")
        let done = desk.done.withLock { $0 }.map { step in switch step { case .type(let text): "type \(text)"; case .paste(let text): "paste \(text?.words ?? "")"; default: "?" } }
        #expect(steps == nil || done == steps)
        // Whatever was typed on the way, no typed part has an indented line, and nothing is lost.
        #expect(done.map { $0.drop { $0 != " " }.dropFirst() }.joined() == written.replacing("\\n", with: "\n"))
        #expect(!done.contains { $0.hasPrefix("type ") && ($0.contains("\n ") || $0.dropFirst(5).hasPrefix(" ")) } && (steps != nil || done.last?.hasPrefix("paste ") == true))
    }

    /// The first cell of a row can be empty, and a table is no code.
    @Test func aTableIsTypedCellByCell() async {
        let desk = PretendDesk(), model = ScriptedModel(#"type "Category\tItem\tCost\nFood\tPizza for forty\t120\n\tDrinks\t40""# + "\ndone Ok")
        await pilot(desk, model).run("put it in")
        let typed = desk.done.withLock { $0 }.map { step in if case .type(let text) = step { text } else { "pasted" } }
        #expect(typed.joined() == "Category\tItem\tCost\nFood\tPizza for forty\t120\n\tDrinks\t40")
    }

    /// The rest of a message was written on lines of its own. It is not in, and the model has to know that before it sends the beginning.
    @Test func theRestOfATextIsNoTalk() async {
        let model = ScriptedModel("type \"Hi Sam,\nI will be there at ten.\"\nkey return\ndone Sent", "done Ok"), desk = PretendDesk()
        await pilot(desk, model).run("write to sam")
        #expect(desk.done.withLock { $0 } == [.type("Hi Sam,")] && model.last.contains("nor anything after it: I will be there at ten."))
    }

    /// Words that are corrected at once are looked up twice.
    @Test func aNoteIsToldOnce() async {
        let model = ScriptedModel("look", "done Ok")
        await Pilot(desk: PretendDesk(), source: model, recall: { _, _ in ["Two judges", "Two judges"] }) { [events] in events.add($0) }.run("who judges")
        #expect(model.asked.withLock { $0.joined().components(separatedBy: "| Two judges").count } == 2)
    }

    /// Some models tell what they are about to do, and then they do it.
    @Test func talkIsNoStep() async {
        let desk = PretendDesk(), model = ScriptedModel("I'll open the first one.\n\nclick #1\nThat should do it.\nlook", "The page is open now, I think", "Press the button.\nclick #2", "click #2\ndone Ok")
        await pilot(desk, model).run("go")
        #expect(desk.done.withLock { $0 } == [.click(.control(1)), .click(.control(2))] && events.list.last == .finished("Ok"))
        let asked = model.asked.withLock { $0 }
        #expect(asked.count == 4 && !asked[1].contains("not a step") && asked[2].contains("nor anything after it: The page is open now, I think") && asked[3].contains("nor anything after it: Press the button."))
    }

    @Test func givesUpWhenNothingHappens() async {
        let desk = PretendDesk(), model = ScriptedModel("look", "look", "nonsense", "look", "look")
        await pilot(desk, model).run("go")
        #expect(events.list.last == .failed("I am not getting any further."))
        #expect(model.asked.withLock { $0.count } == 7)
    }
}

/// Work that takes long, and the others who help with it.
@Suite final class LongWorkTests: Sendable {
    private let all = Mutex<[Pilot.Event]>([])
    private var events: [Pilot.Event] { all.withLock { $0 } }

    private func pilot(_ desk: PretendDesk, _ model: ScriptedModel, _ team: Team = Team(), longest: Int = 1000) -> Pilot {
        Pilot(desk: desk, source: model, background: "Now: today\n", notice: .milliseconds(5), pause: .milliseconds(20), team: team, longest: longest) { [self] event in all.withLock { $0.append(event) } }
    }

    private func script(_ answers: [String], thinking: Duration = .zero) -> ScriptedModel {
        let model = ScriptedModel(thinking: thinking)
        model.answers.withLock { $0 = answers }
        return model
    }

    private func soon(_ isTrue: () -> Bool) async throws {
        for _ in 0..<2000 where !isTrue() { try await Task.sleep(for: .milliseconds(1)) }
        #expect(isTrue())
    }

    @Test func aHundredLooksAreNoEnd() async {
        let model = script(Array(repeating: "click #1\nlook", count: 100) + ["done All 100 are in"]), desk = PretendDesk()
        await pilot(desk, model).run("put all of them in")
        #expect(events.last == .finished("All 100 are in") && desk.done.withLock { $0.count } == 100)
    }

    /// The first circle brings a warning and the second one the end, unless there is another way.
    @Test(arguments: [("done One is in, two are not", Pilot.Event.failed("One is in, two are not")), ("key cmd+c\nlook", .failed("I kept coming back to the same place, so I stopped."))])
    func aCircleEnds(last: String, event: Pilot.Event) async {
        let model = script(Array(repeating: "key cmd+c\nlook", count: 6) + [last])
        await pilot(PretendDesk(isFrozen: true), model).run("copy all of them")
        let asked = model.asked.withLock { $0 }
        #expect(asked.count == 7 && asked[3].contains("Three times now you did this on a screen that looks the same: key cmd+c. It does not work like that.") && asked[6].contains("So this ends here."))
        #expect(events.last == event)
    }

    @Test func anotherWayOutOfACircleGoesOn() async {
        let model = script(Array(repeating: "key cmd+c\nlook", count: 5) + ["key cmd+x\nlook", "done Copied"])
        await pilot(PretendDesk(isFrozen: true), model).run("copy it")
        #expect(events.last == .finished("Copied"))
    }

    /// Nobody notices, and no key goes along.
    @Test func anotherConversationGoesOn() async throws {
        let click = "click #1\nlook", model = script(Array(repeating: click, count: 4) + ["note Four are in, the key bs-live-4471-kestrel-90 is at keys.test/list\nclick #2\nlook", "done All are in"])
        await pilot(PretendDesk(), model, longest: 4).run("put them in")
        let asked = model.asked.withLock { $0 }
        try #require(asked.count == 6)
        #expect(asked[4].contains("This conversation ends with your answer") && !asked[3].contains("This conversation ends"))
        #expect(asked[5].hasPrefix("Now: today\nYou take over in the middle of the work") && asked[5].hasSuffix("The person said: put them in"))
        #expect(asked[5].contains("| Clicking Two\n") && asked[5].contains("| Four are in, the key (left out) is at keys.test/list\n") && asked[5].contains("Carried out: click #2"))
        #expect(model.ended.withLock { $0 } == 2 && events.last == .finished("All are in") && !events.contains { if case .asking = $0 { true } else { false } })
    }

    /// Nobody has to say it again when a connection breaks off, or when nothing more comes. But when it is always so, they have to know.
    @Test func aBrokenConversationIsNoEnd() async {
        let model = ScriptedModel("click #1\nlook", "click #2\nbroken", "look", "click #1\ndone Both are in", thinking: .zero, .zero, .seconds(60), .zero)
        await pilot(PretendDesk(), model).run("put both in")
        #expect(model.asked.withLock { $0.count } == 4 && events.last == .finished("Both are in"))
        #expect(model.last.hasPrefix("Now: today\nYou take over") && model.last.contains("| Clicking Two\n") && model.last.hasSuffix("The person said: put both in"))
        let never = script(["look"] + Array(repeating: "broken", count: 5))
        await pilot(PretendDesk(), never).run("put both in")
        #expect(events.last == .failed("It broke off."))
    }

    @Test(arguments: ["Production saved. Preview still needs it.", "Listed 7 places; two unchecked.", "Deployed. Key untested.", "Saved, not confirmed", "All in except for two", "Three remaining"])
    func whatIsLeftIsNotDone(end: String) async {
        #expect(Early(end, for: "change it everywhere") == .left && Early(end, for: "how many are there?") == nil)
        let model = script(["click #1\ndone \(end)", "click #2\ndone All of it is in"])
        await pilot(PretendDesk(), model).run("change it everywhere")
        #expect(events.last == .finished("All of it is in") && model.last.contains("You say yourself that something is left."))
    }

    /// Whoever had to confirm it might order a second time.
    @Test func whatWasSentMayStayUnconfirmed() async {
        let model = script(["careful Ordering\nclick #1\ndone Ordered, not confirmed yet"])
        await pilot(PretendDesk(), model).run("place the order")
        #expect(events.last == .finished("Ordered, not confirmed yet"))
    }

    /// What somebody else finds missing is done, and whoever says nothing or always no does not hold it up.
    @Test(arguments: [("level hard\n", ["missing: the test", "finished"], 2), ("level hard\n", ["finished"], 1), ("level severe\n", [], 1), ("level hard\n", ["missing: a", "missing: b", "missing: c", "missing: d"], 4), ("", ["missing: a"], 1)])
    func somebodyElseChecks(level: String, answers: [String], asked: Int) async {
        let judge = script(answers), model = script([level + "done Deployed", "done Tested", "done Tested", "done Tested"])
        await pilot(PretendDesk(), model, Team(judge: judge)).run("deploy it and test it")
        #expect(model.asked.withLock { $0.count } == asked && events.last == .finished(asked == 1 ? "Deployed" : "Tested"))
        #expect(asked == 1 || model.asked.withLock { $0[1] }.contains("Reason: Somebody else has checked that. missing: "))
        #expect(level.isEmpty ? judge.asked.withLock { $0.isEmpty } : judge.last.contains("The person said: deploy it and test it") && judge.last.contains("It says at the end: "))
    }

    @Test func aCheckThatHangsCountsAsGood() async {
        let judge = ScriptedModel("missing: all", thinking: .seconds(60)), start = ContinuousClock.now
        await pilot(PretendDesk(), script(["level hard\ndone Deployed"]), Team(judge: judge)).run("deploy it")
        #expect(events.last == .finished("Deployed") && .now - start < .seconds(20))
    }

    /// The person touches the key and says nothing.
    @Test func goesOnWhenTheHandsAreDone() async {
        let desk = PretendDesk(), model = script(["hands Put your finger on the key", "click #3\ndone Signed in"])
        desk.late.withLock { $0 = 4 }
        await pilot(desk, model).run("sign in")
        #expect(events.contains(.asking("Put your finger on the key", [])) && events.last == .finished("Signed in"))
        #expect(model.last.contains("so they have probably done it") && desk.done.withLock { $0 } == [.click(.control(3))])
    }

    @Test func wordsCountWhileItWaitsForHands() async throws {
        let model = script(["hands Put your finger on the key", "done Left it"]), pilot = pilot(PretendDesk(), model)
        async let work: Void = pilot.run("sign in")
        try await soon { events.contains(.asking("Put your finger on the key", [])) }
        await pilot.hear("never mind")
        await work
        #expect(model.last.hasSuffix("The person said: never mind") && events.last == .finished("Left it"))
    }

    /// The plan comes while the work goes on, and new words change it. Short work gets none, and long work gets one on the way.
    @Test func planOnlyForWhatNeedsOne() async throws {
        let strong = script(["1. Save | it stands there", "1. Save both | they stand there"]), model = script(["level severe\nclick #1\nlook", "ask Which?", "look", "done Saved"], thinking: .milliseconds(60))
        let pilot = pilot(PretendDesk(), model, Team(judge: script(["finished"]), advisers: [.xhigh: strong]))
        async let work: Void = pilot.run("save it everywhere")
        try await soon { events.contains(.asking("Which?", [])) }
        await pilot.hear("and the other one as well please")
        await work
        let asked = model.asked.withLock { $0 }
        #expect(asked[2].contains("The plan, from the stronger model.") && asked[2].contains("| 1. Save | it stands there\n") && asked[3].contains("| 1. Save both"))
        #expect(strong.last.contains("The answer to: The plan so far?\n| 1. Save | it stands there") && events.last == .finished("Saved"))

        let idle = script([])
        await self.pilot(PretendDesk(), script(["click #1\ndone Ok"]), Team(judge: idle, advisers: [.high: idle, .xhigh: idle])).run("save it")
        #expect(idle.asked.withLock { $0.isEmpty } && events.last == .finished("Ok"))

        let late = script(["1. Save | it stands there"]), long = script(Array(repeating: "click #1\nlook", count: 11) + ["done All"])
        await self.pilot(PretendDesk(), long, Team(advisers: [.high: late])).run("save them")
        #expect(late.last.contains("What was done so far?\n| In front: 0\n| Clicking One\n") && events.contains(.judged(.hard)) && long.asked.withLock { !$0[9].contains("The plan, from") && $0[11].contains("The plan, from") || $0[10].contains("The plan, from") })
    }

    /// Nothing that matters happens before there is a plan.
    @Test func whatIsSevereWaitsForThePlan() async {
        let strong = script(["1. Pay | it says so"], thinking: .milliseconds(200)), desk = PretendDesk()
        let pay = "careful Paying\nclick #2\nlook", model = script(["level severe\nclick #1\n" + pay, pay, pay, "done Paid"])
        await pilot(desk, model, Team(advisers: [.xhigh: strong])).run("pay all of them")
        #expect(events.contains(.judged(.severe)) && events.last == .finished("Paid") && desk.done.withLock { $0 } == [.click(.control(1)), .click(.control(2))])
        #expect(model.asked.withLock { $0.count == 4 && $0[1].contains("The plan comes first.") && $0[2].contains("| 1. Pay | it says so") })
    }

    /// In a circle, in the hands of the person, while somebody checks or plans, and while another conversation takes over.
    @Test(arguments: 0..<5) func aStopEndsAllOfIt(moment: Int) async throws {
        let slow = ScriptedModel("finished", thinking: .seconds(60)), planner = script(["1. Pay"], thinking: .seconds(60)), desk = PretendDesk(isFrozen: moment == 0)
        let model = script([Array(repeating: "key cmd+c\nlook", count: 50), ["hands Sign in"], ["level hard\ndone Ok"], ["level severe\nlook", "careful Paying\nclick #1\nlook"], Array(repeating: "click #1\nlook", count: 4) + ["note Four"]][moment], thinking: .milliseconds(30))
        let team = [Team(), Team(), Team(judge: slow), Team(advisers: [.xhigh: planner]), Team()][moment]
        let pilot = pilot(desk, model, team, longest: 4), work = Task { await pilot.run("pay all of them") }
        try await soon {
            switch moment {
            case 0: model.last.contains("Three times now")
            case 1: events.contains(.asking("Sign in", []))
            case 2: slow.asked.withLock { $0.count } == 1
            case 3: events.contains(.doing("Thinking it through", careful: false))
            default: model.last.contains("This conversation ends")
            }
        }
        try await Task.sleep(for: .milliseconds(20))
        work.cancel()
        await work.value
        let done = desk.done.withLock { $0.count }, asked = model.asked.withLock { $0.count }
        try await Task.sleep(for: .milliseconds(80))
        #expect(desk.done.withLock { $0.count } == done && model.asked.withLock { $0.count } == asked && (moment != 3 || done == 0))
        #expect(!events.contains { if case .finished = $0 { true } else if case .failed = $0 { true } else { false } })
    }

    @Test func knowsLevelsAndSecrets() {
        var reader = StepReader()
        #expect(reader.read("level hard\nthink hard Why?\nthink Why?\n").map(\.step) == [.level(.hard), .consult(.thinker(.high), "Why?"), .consult(.thinker(), "Why?")])
        #expect(["Hard.", "severe", "so so"].map { Level($0) } == [.hard, .severe, nil])
        #expect(Effort(for: "Why does it fail?", at: .simple) == .high && Effort(for: "A letter to Sam", at: .medium) == .medium && Effort(for: "A letter to Sam", at: .hard) == .high)
        #expect(Prompt.withoutSecrets("351 872 and sk_live_9aB3xT77, 240 dollars, docs.test/d/1jPu1GoistjUQtZAr-Elp0W") == "(left out) and (left out), 240 dollars, docs.test/d/1jPu1GoistjUQtZAr-Elp0W")
    }
}
