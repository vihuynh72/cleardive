import CoreGraphics
import Testing
@testable import DiveCore

@Suite struct PatchTests {
    /// Dark, with squares of a colour, and a dot in the middle of each when they are to have one.
    private func picture(_ squares: [(x: Int, y: Int)], color: UInt32 = 0xC5F24A, dot: UInt32? = nil, _ body: (Pixels) -> Void) {
        let width = 400, height = 300, row = 416
        var all = [UInt32](repeating: 0x111110, count: row * height)
        for square in squares {
            for y in 0..<54 { for x in 0..<54 { all[(square.y + y) * row + square.x + x] = color } }
            if let dot { for y in 24..<30 { for x in 24..<30 { all[(square.y + y) * row + square.x + x] = dot } } }
        }
        all.withUnsafeBufferPointer { body(Pixels($0.baseAddress!, width: width, height: height, row: row)) }
    }

    private let all = CGRect(x: 0, y: 0, width: 400, height: 300)

    @Test func findsWhatLooksTheSame() {
        var patch: Patch?
        picture([(20, 20)]) { patch = Patch(around: 40, 50, in: $0) }
        // Somewhere else and a little different in colour, as after a fade.
        picture([(200, 120), (60, 220)], color: 0xC0EE4C) {
            #expect(patch?.places(in: $0, area: all) == [CGPoint(x: 227, y: 147), CGPoint(x: 87, y: 247)])
            #expect(patch?.places(in: $0, area: CGRect(x: 0, y: 200, width: 400, height: 100)) == [CGPoint(x: 87, y: 247)])
        }
        picture([(200, 120)], color: 0x8F1D1D) { #expect(patch?.places(in: $0, area: all) == []) }
    }

    @Test func tellsApartWhatIsWrittenOnIt() {
        var patch: Patch?
        picture([(20, 20)], dot: 0xFFFFFF) { patch = Patch(around: 47, 47, in: $0) }
        picture([(200, 120)], dot: 0xFFFFFF) { #expect(patch?.places(in: $0, area: all).count == 1) }
        picture([(200, 120)]) { #expect(patch?.places(in: $0, area: all) == []) }
    }

    @Test func theGroundStandsForNothing() {
        picture([(20, 20)]) {
            #expect(Patch(around: 200, 200, in: $0)?.places(in: $0, area: all) == [])
            #expect(Patch(around: 3, 200, in: $0) == nil)
        }
    }
}
