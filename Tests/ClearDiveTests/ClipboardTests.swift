import AppKit
import DiveCore
import Testing
@testable import ClearDive

/// On a clipboard of its own, never on that of the person.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) final class ClipboardTests {
    private let board = NSPasteboard.withUniqueName()

    init() {
        board.clearContents()
        board.setString("my own", forType: .string)
    }

    isolated deinit { board.releaseGlobally() }

    @Test(.enabled(if: NSPasteboard.withUniqueName().accessBehavior == .alwaysAllow)) func givesThePersonsTextBack() async throws {
        let clipboard = try #require(Clipboard(Answer.Text("# Tasks", isFormatted: true), on: board))
        #expect(board.string(forType: .html)?.contains("<body><h1>Tasks</h1></body>") == true && board.string(forType: .string) == "# Tasks")
        #expect(await Task.detached { clipboard.isTaken() }.value)
        clipboard.putBack()
        #expect(board.string(forType: .string) == "my own")
        let ignored = try #require(Clipboard(Answer.Text("x"), on: board))
        #expect(await Task.detached { !ignored.isTaken() }.value)
        // Somebody has copied something else meanwhile.
        board.clearContents()
        board.setString("newer", forType: .string)
        ignored.putBack()
        #expect(board.string(forType: .string) == "newer")
    }

    /// What an app copies for us is read, and leaves no trace.
    @Test(.enabled(if: NSPasteboard.withUniqueName().accessBehavior == .alwaysAllow)) func readsWhatAnAppCopies() async throws {
        let clipboard = try #require(Clipboard(Answer.Text(""), on: board))
        async let text = clipboard.copied()
        try await Task.sleep(for: .milliseconds(50))
        board.clearContents()
        board.setString("the whole document", forType: .string)
        #expect(await text == "the whole document")
        clipboard.putBack()
        #expect(board.string(forType: .string) == "my own")
        // An app that copies nothing.
        let other = try #require(Clipboard(Answer.Text(""), on: board))
        #expect(await other.copied() == nil)
        other.putBack()
        #expect(board.string(forType: .string) == "my own")
    }

    @Test func writesWhatDocumentsTake() {
        let html = { (text: String) in Clipboard.html(text).replacing(#/ (class|style)="[^"]*"/#, with: "") }
        #expect(html("# Tasks\n\n- **Sam**: write `a < b`\n  - twice\n- [Send](https://a.example/?b=1&c)\n\nBye")
            == "<h1>Tasks</h1><ul><li><b>Sam</b>: write <code>a &lt; b</code><ul><li>twice</li></ul></li>"
            + "<li><a href=\"https://a.example/?b=1&amp;c\">Send</a></li></ul><p>Bye</p>")
        #expect(html("Today:\n- [ ] Mail\n- [x] **Room**") == "<p>Today:</p><p>☐ Mail</p><p>☑\u{FE0E} <b>Room</b></p>")
        #expect(html("| Who | What |\n|---|---|\n| Sam | Mail |").hasSuffix(
            "<tr><th>Who</th><th>What</th></tr><tr><td>Sam</td><td>Mail</td></tr></table>"))
        #expect(html("Dear Sam,\nthank you.") == "<p>Dear Sam,<br>thank you.</p>")
    }
}
