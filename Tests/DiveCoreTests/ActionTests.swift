import Foundation
import Testing
@testable import DiveCore

@Suite struct KeyChordTests {
    @Test(arguments: [
        ("cmd+shift+t", [.command, .shift], .character("t")), ("Ctrl + C", .control, .character("c")),
        ("enter", [], .code(36)), ("page down", [], .code(121)), ("Page_Down", [], .code(121)),
        ("option+left arrow", .option, .code(123)), ("F5", [], .code(96)), ("volume up", [], .media(.volumeUp)),
        ("+", [], .character("+")), ("cmd++", .command, .character("+")), ("cmd+-", .command, .character("-")),
    ] as [(String, Modifiers, KeyChord.Key)])
    func reads(text: String, modifiers: Modifiers, key: KeyChord.Key) throws {
        let chord = try KeyChord(text)
        #expect(chord.modifiers == modifiers)
        #expect(chord.key == key)
    }

    @Test(arguments: [
        ("cmd+banana", "There is no key called \"banana\"."),
        ("hyper+c", "\"hyper\" in \"hyper+c\" is not a key that can be held."),
        ("cmd+", "\"cmd+\" needs a key to press, as in \"cmd+c\"."),
        ("shift", "\"shift\" needs a key to press, as in \"cmd+c\"."),
        ("", "\"\" needs a key to press, as in \"cmd+c\"."),
        ("cmd+mute", "\"mute\" cannot be combined with other keys."),
    ])
    func refuses(text: String, reason: String) {
        #expect(throws: ActionError.refused(reason)) { try KeyChord(text) }
    }

    @Test func piecesStayShortAndKeepEmojiWhole() {
        let text = String(repeating: "a", count: 19) + "🌊" + String(repeating: "é", count: 50)
        let pieces = typingPieces(of: text)
        #expect(pieces.map(\.count) == [19, 20, 20, 12])
        #expect(pieces.map { String(decoding: $0, as: UTF16.self) }.joined() == text)
        #expect(typingPieces(of: "").isEmpty)
        // A short text goes letter by letter, or a drop-down menu would not take it.
        #expect(typingPieces(of: "Tuấn 👩‍👩‍👧").map { String(decoding: $0, as: UTF16.self) } == ["T", "u", "ấ", "n", " ", "👩‍👩‍👧"])
    }
}

@Suite struct GateTests {
    @Test func stopEndsEarlierTicketsOnly() {
        let gate = Gate()
        let old = gate.ticket()
        #expect(gate.isOpen(old))
        gate.stop()
        #expect(!gate.isOpen(old))
        #expect(gate.isOpen(gate.ticket()))
    }

    @Test func holdsWithManyThreads() {
        let gate = Gate()
        let first = gate.ticket()
        DispatchQueue.concurrentPerform(iterations: 10_000) { _ in
            let mine = gate.ticket()
            gate.stop()
            #expect(!gate.isOpen(mine) && !gate.isOpen(first))
        }
        #expect(gate.isOpen(gate.ticket()))
    }
}
