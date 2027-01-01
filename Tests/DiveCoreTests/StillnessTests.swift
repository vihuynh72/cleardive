import CoreGraphics
import Foundation
import Testing
@testable import DiveCore

/// The sizes are what macOS reported for these things in Chromium, WebKit and AppKit.
@Suite struct StillnessTests {
    static let window = CGRect(x: 100, y: 100, width: 1000, height: 700)
    static let paragraph = CGRect(x: 120, y: 300, width: 397, height: 21)

    /// How many milliseconds after a call at 10 seconds the region counts as still.
    private func wait(_ changed: CGRect..., drawn: CGRect? = nil, at times: [TimeInterval] = [10.05],
                      in region: CGRect? = window) -> Double {
        var stillness = Stillness()
        for time in times {
            for changed in changed { stillness.add(drawn: drawn ?? changed, changed: changed, at: time) }
        }
        return ((stillness.rest(in: region, since: 10) - 10) * 1000).rounded()
    }

    @Test func aStillScreenOnlyTakesThePause() {
        #expect(wait() == 120)
        // What moved before the call says nothing about what the last click will do.
        #expect(wait(Self.paragraph, at: [9.98]) == 120)
    }

    @Test func aLoadingPageHoldsItUpUntilItsLastChange() {
        #expect(wait(Self.paragraph) == 170)
        #expect(wait(Self.paragraph, at: [10.05, 10.15, 10.25]) == 370)
    }

    @Test(arguments: [(1, 19), (10, 26), (34, 34), (48, 49), (60, 60)])
    func cursorsAndSmallSpinnersDoNot(width: Int, height: Int) {
        #expect(wait(CGRect(x: 300, y: 300, width: width, height: height), at: [9.5, 10.05]) == 120)
    }

    @Test func aPageThatFillsUpInSmallPiecesDoes() {
        var stillness = Stillness()
        for (i, time) in [9.9, 10.0, 10.1].enumerated() {
            let icon = CGRect(x: 200 + 50 * i, y: 300, width: 44, height: 44)
            stillness.add(drawn: icon, changed: icon, at: time)
        }
        #expect(abs(stillness.rest(in: Self.window, since: 10) - 10.22) < 0.001)
        // But only something larger shows that a click has done something.
        #expect(!stillness.hasChanged(in: Self.window, since: 9))
        stillness.add(drawn: Self.paragraph, changed: Self.paragraph, at: 10.2)
        #expect(stillness.hasChanged(in: Self.window, since: 10.1) && !stillness.hasChanged(in: Self.window, since: 10.2))
        #expect(!stillness.hasChanged(in: CGRect(x: 0, y: 0, width: 100, height: 100), since: 10.1))
    }

    @Test func whatLooksDifferentCountsAndNotWhatWasDrawnAgain() {
        let strip = CGRect(x: 100, y: 200, width: 1000, height: 177), bar = CGRect(x: 100, y: 180, width: 441, height: 3)
        #expect(wait(CGRect(x: 300, y: 260, width: 10, height: 8), drawn: strip, at: [9.5, 10.05]) == 120)
        #expect(wait(Self.paragraph, drawn: strip) == 170)
        #expect(wait(CGRect(x: 534, y: 180, width: 7, height: 2), drawn: bar) == 170)
    }

    @Test func onlyTheRegionCounts() {
        let videoBeside = CGRect(x: 1096, y: 150, width: 400, height: 225)
        let videoBehindTheCorner = CGRect(x: 1080, y: 780, width: 400, height: 225)
        #expect(wait(videoBeside, videoBehindTheCorner, at: [9.5, 10.05]) == 120)
        #expect(wait(videoBeside, in: nil) == 170)
        #expect(wait(Self.window.insetBy(dx: -50, dy: -50)) == 170)
    }

    /// A menu of plain texts opens. Each of its words is smaller than what counts on its own, and is new all the same.
    @Test func wordsComeWithTheirMenu() {
        var stillness = Stillness()
        let menu = CGRect(x: 100, y: 100, width: 220, height: 300), word = CGRect(x: 112, y: 138, width: 41, height: 17)
        stillness.add(drawn: menu, changed: menu, at: 10)
        #expect(!stillness.hasChanged(in: word, since: 9) && stillness.hasChanged(around: word, since: 9))
        #expect(!stillness.hasChanged(around: word, since: 11) && !stillness.hasChanged(around: word.offsetBy(dx: 400, dy: 0), since: 9))
        // A few seconds later it is still known, although other things have moved meanwhile.
        for i in 0..<40 { stillness.add(drawn: CGRect(x: 900, y: 0, width: 90, height: 90), changed: CGRect(x: 900, y: 0, width: 90, height: 90), at: 10 + Double(i) / 10) }
        #expect(stillness.hasChanged(around: word, since: 9))
    }
}
