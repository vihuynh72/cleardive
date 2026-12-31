import CoreGraphics
import Testing
@testable import DiveCore

@Suite struct TagsTests {
    private let area = CGRect(x: 100, y: 50, width: 800, height: 600)
    private func tags(_ frames: [CGRect]) -> Tags { Tags(frames.map { Control(kind: "button", name: "", frame: $0) }, in: area) { $0 > 9 ? 22 : 15 } }

    @Test func countsAsPeopleRead() {
        let frames = [CGRect(x: 500, y: 103, width: 80, height: 20), CGRect(x: 120, y: 300, width: 80, height: 20), CGRect(x: 120, y: 100, width: 80, height: 20)]
        #expect(tags(frames).all.map(\.control) == [3, 1, 2])
    }

    @Test func leavesOutWhatNobodySees() {
        // Below the window, a line without height, and a button in a link of the same size.
        let link = CGRect(x: 200, y: 200, width: 100, height: 30)
        #expect(tags([CGRect(x: 200, y: 700, width: 50, height: 20), CGRect(x: 200, y: 400, width: 300, height: 1), link, link.insetBy(dx: 5, dy: 5)]).all.map(\.control) == [4])
        // Half in view is enough.
        #expect(tags([CGRect(x: 850, y: 200, width: 100, height: 30)]).all.map(\.control) == [1])
        #expect(tags([]).all.isEmpty)
    }

    /// Numbered among themselves, but they keep their place in the list.
    @Test func canBeOnlyForSome() {
        let frames = (0..<5).map { CGRect(x: 200, y: 100 + 60 * CGFloat($0), width: 90, height: 28) }
        let some = Tags(frames.map { Control(kind: "link", name: "reply", frame: $0) }, chosen: [1, 3, 4], in: area) { _ in 15 }
        #expect(some.all.map(\.control) == [2, 4, 5])
    }

    @Test func knowWhatCannotBeTakenBack() {
        func isFinal(_ controls: [Control]) -> [Bool] { Tags(controls, in: area) { _ in 15 }.all.map(\.isFinal) }
        let left = CGRect(x: 200, y: 200, width: 90, height: 28), right = CGRect(x: 400, y: 200, width: 90, height: 28)
        #expect(isFinal([Control(kind: "button", name: "Cancel", frame: left), Control(kind: "button", name: "Delete", frame: right)]) == [false, true])
        // It counts for the link around it too.
        #expect(isFinal([Control(kind: "link", name: "", frame: left), Control(kind: "button", name: "Buy now", frame: left.insetBy(dx: 2, dy: 2))]) == [true])
    }

    @Test func hideNothing() {
        // A menu, and two buttons one above the other.
        let words = [CGRect(x: 130, y: 60, width: 50, height: 18), CGRect(x: 210, y: 60, width: 60, height: 18), CGRect(x: 130, y: 90, width: 90, height: 28), CGRect(x: 130, y: 122, width: 90, height: 28)]
        #expect(tags(words).all.map(\.frame) == words.map { CGRect(x: $0.minX - 16, y: $0.midY - 7.5, width: 15, height: 15) })
        // There is no room in front of the second one.
        let close = [CGRect(x: 130, y: 90, width: 90, height: 28), CGRect(x: 226, y: 90, width: 90, height: 28)]
        #expect(tags(close).all.map(\.frame)[1] == CGRect(x: 226, y: 78, width: 15, height: 15))
    }

    @Test func standBesideEachOther() {
        // Icons in a row, as close as in a toolbar, at the top of the window.
        let icons = (0..<12).map { CGRect(x: 110 + CGFloat($0) * 26, y: 50, width: 24, height: 24) }, all = tags(icons).all.map(\.frame)
        #expect(all.count == 12 && all.allSatisfy(area.contains))
        for (i, one) in all.enumerated() { #expect(!all.dropFirst(i + 1).contains { $0.intersects(one) }, "\(i + 1)") }
        #expect(tags((0..<400).map { CGRect(x: 100 + CGFloat($0 % 20) * 40, y: 50 + CGFloat($0 / 20) * 30, width: 20, height: 20) }).all.count == 250)
    }

    @Test(arguments: [("Seven.", 7, MouseButton.left, 1), ("click number 12", 12, .left, 1), ("Okay, click on the forty-two, please", 42, .left, 1), ("127", 127, .left, 1),
                      ("double click three", 3, .left, 2), ("right-click 5", 5, .right, 1), ("to", 2, .left, 1), ("Too.", 2, .left, 1), ("for", 4, .left, 1), ("one hundred", 100, .left, 1),
                      ("one hundred and twelve", 112, .left, 1), ("one twenty-three", 123, .left, 1), ("two hundred five", 205, .left, 1)])
    func hearsWhichOne(said: String, number: Int, button: MouseButton, count: Int) {
        #expect(CommandMatcher.pick(in: said) == .pick(number, button: button, count: count))
    }

    @Test(arguments: ["open the first one", "zero", "click", "seven or eight", "seven eight", "scroll down", "", "stop"])
    func hearsNoNumberInTheRest(said: String) { #expect(CommandMatcher.pick(in: said) == nil) }
}
