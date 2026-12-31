import Foundation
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

    /// Whatever name a model comes up with, it stays in the folder and is a text.
    @Test func makesOnlyTextsAndOnlyInItsFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "made-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, file) in [("cat cafe.html", "cat cafe.html"), ("../../trip.csv", "trip.csv"), ("/etc/plan.md", "plan.md"), ("a.ics", "a.ics"), ("a.svg", "a.svg")] {
            let made = try Apps.write("é", as: name, in: folder)
            #expect(try made.path == folder.appending(path: file).path && String(contentsOf: made, encoding: .utf8) == "é", "\(name)")
        }
        for name in ["a.pdf", "a.docx", "a.py", "a.command", "a", "", ".."] {
            #expect(throws: (any Error).self, "\(name)") { try Apps.write("x", as: name, in: folder) }
        }
    }
}
