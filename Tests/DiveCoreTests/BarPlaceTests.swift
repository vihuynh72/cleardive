import CoreGraphics
import Testing
@testable import DiveCore

@Suite struct BarPlaceTests {
    let bar = CGSize(width: 330, height: 72), screen = CGRect(x: 0, y: 70, width: 1512, height: 879)

    func place(_ window: CGRect) -> BarPlace { BarPlace(of: bar, at: window, on: screen) }

    @Test func standsBelowTheWindowWhereThereIsRoom() {
        let place = place(CGRect(x: 400, y: 200, width: 740, height: 700))
        #expect(place.side == .below && place.frame == CGRect(x: 810, y: 120, width: 330, height: 72))
    }

    @Test func standsBesideATallWindowWhereThereIsMoreRoom() {
        let left = place(CGRect(x: 763, y: 70, width: 740, height: 879)), right = place(CGRect(x: 10, y: 70, width: 740, height: 879))
        #expect(left.side == .left && left.frame.maxX == 755 && left.frame.minY == 749)
        #expect(right.side == .right && right.frame.minX == 758 && right.frame.minY == 749)
    }

    @Test func standsAboveAWideWindowAtTheBottom() {
        let place = place(CGRect(x: 100, y: 70, width: 1300, height: 700))
        #expect(place.side == .above && place.frame.minY == 778 && place.frame.maxX == 1400)
    }

    @Test func standsInTheWindowOnlyWhenThereIsNoRoomAround() {
        let place = place(CGRect(x: 0, y: 40, width: 1512, height: 909))
        #expect(place.side == .inside && place.frame == CGRect(x: 1174, y: 78, width: 330, height: 72))
    }

    /// Whatever the window does, also on a second screen that starts somewhere else.
    @Test func coversNothingAndStaysOnTheScreen() {
        let screen = CGRect(x: -1920, y: -300, width: 1920, height: 1055)
        for x in stride(from: -2300.0, to: -100, by: 90) {
            for y in stride(from: -700.0, to: 500, by: 90) {
                for height in [420.0, 760, 1055] {
                    let window = CGRect(x: x, y: y, width: 740, height: height), place = BarPlace(of: bar, at: window, on: screen)
                    #expect(screen.contains(place.frame), "\(window)")
                    #expect(place.side == .inside || !place.frame.intersects(window), "\(window)")
                }
            }
        }
    }
}
