import DiveCore
import Foundation
import Testing
@testable import ClearDive

/// A person at a pretend Mac. Each step says what they do, and what they see and hear then.
@MainActor private final class Walk {
    static let essay = PretendFocusDesk.essay, video = PretendFocusDesk.video
    nonisolated static let question = "listens: Focus is on / What are you working on? Just say it", promise = "Focus is on / I'll bring you back from YouTube, Instagram and the like"
    let stage: Stage, desk: PretendFocusDesk

    init(_ name: String, _ model: PretendModel = PretendModel { _ in "no" }, wakes: Bool = false) {
        stage = Stage(model, wakes: wakes)
        desk = stage.focusDesk
        stage.notch.layout = NotchLayout(screenWidth: 1512, left: 663.5, right: 663.5, inset: 32, menuBar: 33)
    }

    var curtain: String { desk.shown.map { "curtain: \($0.title) / \($0.words) / \($0.button) \($0.seconds)" } ?? "" }
    var seen: String {
        if !curtain.isEmpty { return curtain }
        let rows = stage.notch.copy.rows, lines = [rows.filter { $0.kind == .main }, rows.filter { $0.kind == .quiet }].map { $0.map(\.text).joined(separator: " ") }.filter { !$0.isEmpty }
        return (stage.tape.isOpen ? "listens: " : "") + lines.joined(separator: " / ")
    }

    func step(_ what: String, sees: String, line: Int = #line, _ act: () async -> Void = {}) async {
        await act()
        let isSo = await stage.soon { self.seen == sees }
        #expect(isSo, "\(line), \(what): \(self.seen)")
    }

    func click(sees: String = question) async { await step("click Focus in the menu", sees: sees) { self.stage.conversation.switchFocus() } }
    func say(_ words: String, sees: String) async { await step("say “\(words)”", sees: sees) { await self.stage.say(words) } }
    /// Goes to a place, and is still there at each of these seconds.
    func go(to place: Focus.Place, at times: Double..., sees: String = "") async {
        desk.front = place
        for time in times {
            stage.time = time
            await stage.conversation.focus.step()
        }
        // The notch has said what it had to say by then.
        #expect(curtain == sees, "\(place.label) at \(times)")
    }
    /// Looks again and again, for three seconds, because the model takes a moment to say whether a page belongs to the work.
    func look(until isSo: () -> Bool) async {
        for _ in 0..<150 where !isSo() {
            await stage.conversation.focus.step()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
    var menu: String { stage.conversation.focus.standing ?? "off" }
}

@MainActor @Suite(.serialized, .timeLimit(.minutes(1)), .onAScreen) struct FocusWalkTests {
    @Test func aGoalAndBackByThemselves() async {
        let walk = Walk("a")
        await walk.click()
        await walk.say("I'm working on my essay for English", sees: "listens: Focus: your essay for English")
        await walk.step("go on writing", sees: "")
        await walk.go(to: Walk.essay, at: 0, 720)
        #expect(walk.menu == "your essay for English, 12 min")
        await walk.go(to: Walk.video, at: 721, 723)
        await walk.go(to: Walk.essay, at: 724, 740)
        await walk.step("open the menu and click Focus again", sees: "Focus is off / 12 minutes") { walk.stage.conversation.switchFocus() }
    }

    @Test func silenceAndTheCountdown() async {
        let walk = Walk("b")
        await walk.click()
        await walk.step("say nothing", sees: Walk.promise) { await walk.stage.say("") }
        await walk.go(to: Walk.essay, at: 0, 600)
        await walk.go(to: Walk.video, at: 601, 605, sees: "curtain: Back to work / You are on YouTube / Back 5")
        await walk.go(to: Walk.video, at: 608, sees: "curtain: Back to work / You are on YouTube / Back 2")
        await walk.go(to: Walk.video, at: 610)
        #expect(walk.desk.front == Walk.essay && walk.menu == "10 min")
    }

    /// The film talks, so nobody is asked anything.
    @Test(arguments: [true, false]) func beginsAtAFilm(goesToWork: Bool) async {
        let walk = Walk(goesToWork ? "c, and goes to work" : "c, and stays")
        (walk.desk.front, walk.stage.isLoud) = (Walk.video, true)
        await walk.click(sees: Walk.promise)
        await walk.go(to: Walk.video, at: 0, 15)
        if goesToWork {
            await walk.go(to: Walk.essay, at: 20, 90)
            return await walk.go(to: Walk.video, at: 100, 104, sees: "curtain: Back to work / You are on YouTube / Back 5")
        }
        // Work from the last time is no place to go back to.
        walk.desk.home = Walk.essay
        await walk.go(to: Walk.video, at: 59)
        await walk.go(to: Walk.video, at: 60, sees: "curtain: Open what you want to work on / You are on YouTube / Close this 5")
        await walk.go(to: Walk.video, at: 65)
        #expect(walk.desk.front == nil)
    }

    @Test func aClickByMistake() async {
        let walk = Walk("d")
        await walk.click()
        await walk.click(sees: "Focus is off")
        await walk.click()
        await walk.say("stop", sees: "Focus is off")
        await walk.click()
        // A click on the notch only ends the question.
        await walk.step("click the notch", sees: Walk.promise) { walk.stage.conversation.toggle() }
    }

    @Test func aLectureAndTheNextVideo() async {
        let walk = Walk("e", PretendModel(thinking: .milliseconds(400)) { $0.contains("Graphs") ? "yes" : "no" })
        await walk.click()
        await walk.say("my algorithms class", sees: "listens: Focus: your algorithms class")
        await walk.go(to: Walk.essay, at: 0)
        func video(_ title: String) -> Focus.Place { .init(app: "com.apple.Safari", name: "Safari", title: title, address: "https://youtube.com/watch") }
        await walk.go(to: video("Graphs, lecture 4"), at: 10)
        await walk.look { walk.desk.home?.title == "Graphs, lecture 4" }
        await walk.go(to: video("Graphs, lecture 4"), at: 12, 3000)
        await walk.go(to: video("Cats"), at: 3010)
        walk.stage.time = 3014
        await walk.look { walk.desk.isCovered }
        await walk.go(to: video("Cats"), at: 3014, sees: "curtain: Back to your algorithms class / You are on YouTube / Back 5")
        await walk.step("press Back", sees: "") { walk.desk.shown?.back() }
        #expect(walk.desk.front?.title == "Graphs, lecture 4")
    }

    @Test func iNeedThis() async {
        let walk = Walk("f"), discord = Focus.Place(app: "com.hnc.Discord", name: "Discord", title: "Study group")
        await walk.click()
        await walk.step("say nothing", sees: Walk.promise) { await walk.stage.say("") }
        await walk.go(to: Walk.essay, at: 0)
        await walk.go(to: discord, at: 10, 14, sees: "curtain: Back to work / You are in Discord / Back 5")
        await walk.step("press “I need this”", sees: "Discord is fine until you stop focusing") { walk.desk.shown?.stay() }
        await walk.go(to: Walk.essay, at: 60)
        await walk.go(to: discord, at: 100, 400)
        await walk.go(to: .init(app: "com.apple.Safari", name: "Safari", title: "Reels", address: "https://www.instagram.com"), at: 410, 414, sees: "curtain: Back to work / You are on Instagram / Back 5")
    }

    @Test func dictatesIntoDiscord() async {
        let walk = Walk("g"), discord = Focus.Place(app: "com.hnc.Discord", name: "Discord", title: "Ana")
        walk.stage.conversation.focus.start()
        await walk.go(to: Walk.essay, at: 0)
        await walk.step("hold the key of Downstroke and speak", sees: "") { await walk.stage.other(says: "begin", isElsewhere: true) }
        await walk.go(to: discord, at: 10, 14, 90)
        await walk.step("let go", sees: "") { await walk.stage.other(says: "end", isElsewhere: false) }
        await walk.go(to: discord, at: 91, 94)
        await walk.go(to: discord, at: 95, sees: "curtain: Back to work / You are in Discord / Back 5")
    }

    @Test func putsTheGoalRight() async {
        let walk = Walk("h")
        await walk.click()
        await walk.say("my essay, no, the lab report", sees: "listens: Focus: the lab report")
        await walk.say("no, my taxes", sees: "listens: Focus: your taxes")
        await walk.go(to: Walk.essay, at: 300)
        await walk.click(sees: "Focus is off / 5 minutes")
    }

    /// That they have asked for it makes it no work.
    @Test func asksForTheFilm() async {
        let walk = Walk("i", PretendModel { _ in "click #1\ndone It plays" })
        walk.stage.conversation.focus.start()
        await walk.go(to: Walk.essay, at: 0)
        await walk.stage.open()
        await walk.say("play the cat video on youtube", sees: "listens: It plays")
        await walk.go(to: Walk.video, at: 10, 13)
        await walk.go(to: Walk.video, at: 14, sees: "curtain: Back to work / You are on YouTube / Back 5")
    }

    @Test func lunch() async {
        let walk = Walk("j")
        walk.stage.conversation.focus.start()
        await walk.go(to: Walk.essay, at: 0, 720)
        await walk.go(to: .init(app: "com.apple.loginwindow", name: "the lock screen"), at: 720, 725)
        await walk.go(to: Walk.essay, at: 726)
        #expect(walk.menu == "12 min")
    }

    /// Only what they have in front counts.
    @Test func aFilmOnTheOtherScreen() async {
        let walk = Walk("k")
        walk.stage.conversation.focus.start()
        await walk.go(to: Walk.essay, at: 0, 600)
        await walk.go(to: Walk.video, at: 601, 605, sees: "curtain: Back to work / You are on YouTube / Back 5")
        await walk.step("press Return", sees: "") { walk.desk.shown?.back() }
    }

    @Test func forgetsWhatItWas() async {
        let walk = Walk("l", wakes: true)
        walk.stage.conversation.focus.start()
        walk.stage.conversation.focus.aim(at: "my essay")
        #expect(await walk.stage.soon { walk.stage.tape.isOpen })
        await walk.say("clear dive what am I supposed to do?", sees: "listens: Focus: your essay")
        #expect(await walk.stage.soon { walk.stage.mouth.said == ["Focus: your essay"] })
        #expect(await walk.stage.soon { walk.stage.conversation.talking == nil })
        walk.stage.time = 60
        await walk.say("focus on my taxes", sees: "listens: Focus: your taxes")
        #expect(walk.menu == "your taxes, 1 min")
    }

    /// What is no goal is done as always, and the question stays. Whoever would rather type can.
    @Test func aCommandIsNoGoal() async {
        let walk = Walk("m")
        await walk.click()
        await walk.say("zoom in", sees: "listens: ")
        await walk.step("wait", sees: Walk.question)
        await walk.step("click the keyboard", sees: "What are you working on?") { walk.stage.conversation.type() }
        await walk.step("type “the slides”", sees: "Focus: the slides") { walk.stage.conversation.take(typed: "the slides") }
    }
}
