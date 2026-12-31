import Testing
@testable import ClearDive

@MainActor @Suite struct AppsTests {
    /// Only what is read, looked at or listened to.
    @Test func opensDocumentsAndNoPrograms() {
        for name in ["a.pdf", "my plan.docx", "a.pages", "a.xlsx", "a.txt", "a.md", "a.PNG", "a.mov", "a.mp3", "a.csv"] {
            #expect(Apps.document(at: "~/Documents/\(name)")?.path.hasSuffix("/Documents/\(name)") == true, "\(name)")
        }
        for name in ["a.sh", "a.command", "a.py", "a.scpt", "a.pkg", "a.dmg", "a.terminal", "a.app", "a", "a.workflow", "a.js", "a.unknown", ""] {
            #expect(Apps.document(at: "/tmp/\(name)") == nil, "\(name)")
        }
        #expect(Apps.document(at: "a.pdf") == nil)
    }
}
