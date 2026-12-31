import Testing
@testable import DiveCore

@Suite struct PersonSignsTests {
    @Test func twoQuickEscapesStop() {
        var signs = PersonSigns()
        #expect(signs.key(53, isRepeat: false, at: 10) == .person)
        #expect(signs.key(53, isRepeat: true, at: 10.5) == .person)
        #expect(signs.key(53, isRepeat: false, at: 11) == .stop)
        // The pair is used up, so a third press starts again.
        #expect(signs.key(53, isRepeat: false, at: 11.1) == .person)
        #expect(signs.key(53, isRepeat: false, at: 12.2) == .person)
        #expect(signs.key(0, isRepeat: false, at: 12.3) == .person)
        #expect(signs.key(53, isRepeat: false, at: 12.4) == .person)
    }

    @Test func onlyRealMovementCounts() {
        var signs = PersonSigns()
        #expect(signs.moved(by: 8, at: 1) == nil)
        #expect(signs.moved(by: 1, at: 1.4) == .person)
        #expect(signs.moved(by: 5, at: 2) == nil)
        #expect(signs.moved(by: 5, at: 2.6) == nil)
    }
}
