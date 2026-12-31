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
}
