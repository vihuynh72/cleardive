import AppKit
import Testing
@testable import ClearDive

@MainActor @Suite struct TypingFieldTests {
    /// The window itself stays closed here, or it would take the keyboard from whoever sits at this Mac.
    @Test func keepsWhatWasNotSent() {
        let field = TypingField()
        var ends: [String?] = []
        field.onEnd = { ends.append($0) }
        field.text.string = "open the comments"
        // Nothing happens while it is closed.
        #expect(field.textView(field.text, doCommandBy: #selector(NSResponder.insertNewline)))
        #expect(ends.isEmpty && field.text.string == "open the comments")
        #expect(!field.textView(field.text, doCommandBy: #selector(NSResponder.moveLeft)))
    }

    /// Nobody may read a key over the shoulder, nor find it there the next time.
    @Test func aKeyIsNotShown() {
        let field = TypingField()
        #expect(field.secret is NSSecureTextField && field.secret.stringValue.isEmpty)
        #expect(!field.control(field.secret, textView: field.text, doCommandBy: #selector(NSResponder.moveLeft)))
    }

    @Test func growsWithTheTextUpToFiveLines() {
        let field = TypingField(), line = "one two three four five six seven "
        #expect(field.lines == 0)
        #expect((1...7).map { field.text.string = String(repeating: line, count: $0); return field.lines } == [1, 2, 3, 4, 5, 5, 5])
        #expect(field.text.frame.height > 6 * 22)
    }
}
