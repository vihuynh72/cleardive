import CoreGraphics
import Testing
@testable import DiveCore

@Suite struct PlaceTests {
    @Test func everyPlaceLiesOnTheScreen() {
        // A screen left of the main one, with an odd width.
        let area = CGRect(x: -1511, y: 33, width: 1511, height: 900), size = CGSize(width: 800, height: 600)
        func frame(_ place: Command.Place, _ size: CGSize = size) -> CGRect { place.frame(in: area, size: size) }
        #expect(frame(.left) == CGRect(x: -1511, y: 33, width: 755, height: 900) && frame(.right) == CGRect(x: -755, y: 33, width: 755, height: 900))
        #expect(frame(.top) == CGRect(x: -1511, y: 33, width: 1511, height: 450) && frame(.bottom) == CGRect(x: -1511, y: 483, width: 1511, height: 450))
        #expect(frame(.full) == area && frame(.middle) == CGRect(x: -1155.5, y: 183, width: 800, height: 600))
        // One that is larger than the screen shrinks to it.
        #expect(frame(.middle, CGSize(width: 3000, height: 2000)) == area)
    }

    @Test func aModelCanMoveItToo() {
        var reader = StepReader()
        #expect(reader.read("window left\nwindow Full.\nwindow somewhere\n").map(\.step) == [.window(.left), .window(.full), nil])
    }
}
