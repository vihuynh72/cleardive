import DiveCore
import Foundation
import Synchronization
import Testing
@testable import ClearDive

/// A Mac with one window in front, that only writes down what it is told.
@MainActor final class PretendFocusDesk: FocusDesk {
    static let essay = Focus.Place(app: "com.apple.Pages", name: "Pages", title: "Essay"), video = Focus.Place(app: "com.apple.Safari", name: "Safari", title: "Cats", address: "https://youtube.com/watch")
    var front: Focus.Place? = essay, home: Focus.Place?, returns = 0
    private(set) var shown: CurtainView?

    var isCovered: Bool { shown != nil }
    func place() async -> Focus.Place? { front }
    func remember() async { home = front }
    func goBack(toWork: Bool) async { (front, returns) = (toWork ? home : nil, returns + 1) }
    func cover(with view: CurtainView) { shown = view }
    func uncover() { shown = nil }
}

/// Says always the same, or nothing at all.
private final class OneWord: DriverSource, Driver {
    let word: String?, asked = Mutex<[String]>([])
    init(_ word: String?) { self.word = word }
    func warmUp() async {}
    func next() async throws -> any Driver { self }
    func end() {}
    func look(_ message: String, picture: Data?) -> AsyncThrowingStream<String, Error> {
        asked.withLock { $0.append(message) }
        return AsyncThrowingStream { stream in
            guard let word else { return }
            stream.yield(word)
            stream.finish()
        }
    }
}

@MainActor @Suite final class FocusWatchTests {
    private let desk = PretendFocusDesk()
    private var time = 0.0, isBusy = false, told: [String] = []

    private func watch(_ model: OneWord = OneWord("no"), mayAsk: Bool = true) -> FocusWatch {
        FocusWatch(.init(desk: { [desk] _ in desk }, model: { model }, now: { [unowned self] in time }), isBusy: { [unowned self] in isBusy }, mayAsk: { mayAsk }, pause: {}, tell: { [unowned self] in told.append($0) })
    }

    private func look(_ watch: FocusWatch, at time: Double) async {
        self.time = time
        await watch.step()
    }

    private func soon(_ isTrue: () -> Bool) async -> Bool {
        for _ in 0..<1000 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) }
        return isTrue()
    }

    @Test func bringsThemBackToTheLastPlaceThatWasWork() async {
        let watch = watch()
        watch.start()
        await look(watch, at: 0)
        desk.front = PretendFocusDesk.video
        for (time, seconds) in [(10.0, nil), (13.9, nil), (14, 5), (16.5, 3)] as [(Double, Int?)] {
            await look(watch, at: time)
            #expect(desk.shown?.seconds == seconds)
        }
        #expect(desk.shown?.title == "Back to work" && desk.shown?.words == "You are on YouTube" && desk.shown?.button == "Back" && desk.home == PretendFocusDesk.essay)
        await look(watch, at: 19)
        #expect(!desk.isCovered && desk.front == PretendFocusDesk.essay && desk.returns == 1)
        // The button does not wait for that.
        desk.front = PretendFocusDesk.video
        for time in [20.0, 24] { await look(watch, at: time) }
        let curtain = desk.shown
        curtain?.back()
        curtain?.back()
        #expect(await soon { desk.returns == 2 && !desk.isCovered })
        #expect(watch.stop() == "" && watch.stop() == nil && !watch.isOn)
    }

    @Test func takesNoForAnAnswerOnlyOnce() async {
        let watch = watch()
        watch.start()
        await look(watch, at: 0)
        desk.front = PretendFocusDesk.video
        for time in [0.0, 4] { await look(watch, at: time) }
        desk.shown?.stay()
        #expect(!desk.isCovered && told == ["YouTube is fine until you stop focusing"])
        for time in [5.0, 10] { await look(watch, at: time) }
        #expect(!desk.isCovered && desk.home == PretendFocusDesk.video)
        watch.stop()
    }

    /// Somebody has asked for that page, or for the notch.
    @Test func waitsForWorkOnARequest() async {
        let watch = watch()
        watch.start()
        await look(watch, at: 0)
        desk.front = PretendFocusDesk.video
        for time in [0.0, 4] { await look(watch, at: time) }
        #expect(desk.isCovered)
        isBusy = true
        for time in [5.0, 30] { await look(watch, at: time) }
        #expect(!desk.isCovered && desk.returns == 0)
        isBusy = false
        await look(watch, at: 31)
        #expect(!desk.isCovered)
        await look(watch, at: 35)
        #expect(desk.isCovered)
        watch.stop()
        #expect(!desk.isCovered)
    }

    /// The last one says nothing for the three seconds that it has.
    @Test(arguments: [("yes", false), ("no", true), ("Maybe", true), (nil, true)]) func asksTheModel(word: String?, covers: Bool) async {
        let model = OneWord(word), watch = watch(model)
        watch.start()
        await look(watch, at: 0)
        watch.aim(at: "my essay")
        desk.front = PretendFocusDesk.video
        await look(watch, at: 0)
        #expect(await soon { !model.asked.withLock { $0.isEmpty } })
        // As soon as there is an answer, or none in time, it is known what to do.
        for _ in 0..<1000 where !desk.isCovered && desk.home != PretendFocusDesk.video {
            await look(watch, at: 4)
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(desk.isCovered == covers && desk.shown?.title == (covers ? "Back to your essay" : nil))
        #expect(model.asked.withLock { $0 } == ["Task: my essay\nSite: youtube.com\nTitle: Cats"])
        watch.stop()
    }

    /// With another model than Claude nobody hears of it.
    @Test func theListsDoWithoutAModel() async {
        let model = OneWord("yes"), watch = watch(model, mayAsk: false)
        watch.start()
        await look(watch, at: 0)
        watch.aim(at: "my essay")
        desk.front = PretendFocusDesk.video
        await look(watch, at: 0)
        #expect(await soon {
            Task { await look(watch, at: 4) }
            return desk.isCovered
        })
        #expect(model.asked.withLock { $0.isEmpty })
        watch.stop()
    }
}
