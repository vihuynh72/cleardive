import Foundation
import SQLite3
import Testing
@testable import ClearDive

@Suite final class RecallTests {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    var site: URL { home.appending(path: "code/site") }
    var notes: URL { home.appending(path: ".claude/projects/\(Project.sessions(of: site.path))/memory") }

    init() throws {
        try write("{\"projects\": {\"\(site.path)\": {}}}", to: home.appending(path: ".claude.json"))
        try FileManager.default.createDirectory(at: site.appending(path: ".git"), withIntermediateDirectories: true)
        try write("# Bay Drive\n\nA page about cars and roads.\n\n## Decisions\n\n- The car is red, because Sam likes red cars.\n- |\n- The road has two lanes.",
                  to: site.appending(path: "README.md"))
        try write("- [Judges](judges.md) — a car and a red one", to: notes.appending(path: "MEMORY.md"))
        try write("Two judges come from the red team, and one judge drives a car.", to: notes.appending(path: "judges.md"))
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    func write(_ text: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    func recall() async -> Recall {
        let recall = Recall(home: home)
        await recall.refresh()
        return recall
    }

    @Test func findsWhatWasWrittenDown() async throws {
        let recall = await recall(), found = await recall.passages(about: "Why did we want the car in red?")
        #expect(found.count == 2 && found.contains { $0.hasPrefix("site = Bay Drive, ") && $0.hasSuffix(": Decisions: The car is red, because Sam likes red cars.") }, "\(found)")
        let judges = await recall.passages(about: "Who is judging, and in which team?")
        #expect(judges.first?.contains("Two judges come from the red team") == true, "\(judges)")
        // Most of what is said has nothing to do with any note, and one word alone means little.
        for words in ["Scroll down", "Open the red one", "Play some jazz on YouTube", ""] { #expect(await recall.passages(about: words) == [], "\(words)") }
        // Somebody who has more time gets more, and the file.
        #expect(await recall.passages(about: "the road", isSure: false).first?.hasSuffix(" [\(site.path)/README.md]") == true)
    }

    @Test func keepsUp() async throws {
        let recall = await recall(), readme = site.appending(path: "README.md")
        try write("The car is blue now, says Sam.", to: readme)
        try FileManager.default.setAttributes([.modificationDate: Date.now + 5], ofItemAtPath: readme.path)
        try FileManager.default.removeItem(at: notes.appending(path: "judges.md"))
        await recall.refresh()
        #expect(await recall.passages(about: "Which car does Sam like?").map { $0.contains("blue now") } == [true])
        #expect(await recall.passages(about: "judges of the red team") == [])
    }

    /// In Greenwich an evening in America is already the next day, and a morning in Asia still the one before.
    @Test(arguments: [0, 23]) func datesANoteByTheCalendarHere(hour: Int) async throws {
        let time = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: hour, minute: 30)))
        try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: notes.appending(path: "judges.md").path)
        #expect(await recall().passages(about: "Who is judging, and in which team?").first?.contains(", 2026-12-02: Two judges") == true)
    }

    @Test func aKeyStaysHere() async throws {
        try write("The red car asks its server with sk-proj-a1B2c3D4e5F6g7H8i9J0k1L2 for the road.", to: notes.appending(path: "server.md"))
        let found = await recall().passages(about: "Which server does the car ask?")
        #expect(found.first?.contains("asks its server with … for the road") == true && !found.joined().contains("a1B2"))
        for text in ["postgres://shop:hunter2@db.example.com/shop", "Password: hunter2", "the password is \"hunter2\"", "API_KEY=hunter2x", "PIN: 4711",
                     "app password: abcd efgh ijkl mnop", "id 3f2b8c1e-9a7d-4c55-8e21-0b1c2d3e4f5a", "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"] {
            let left = Recall.withoutKeys(text)
            #expect(left.contains("…") && !["hunter2", "4711", "efgh", "9a7d", "bPxRfi"].contains(where: left.contains), "\(left)")
        }
        for text in ["the internationalization-of-everything", "The key is to write less.", "Key: the thing that matters", "Password reset works again",
                     "The code is in Sources/ClearDive/ControlReader.swift", "https://example.com/a:b", "Vercel project shop-2026, commit 3ae41b4"] {
            #expect(Recall.withoutKeys(text) == text)
        }
    }

    /// As claude-mem has it. Without it, or with other tables, the rest still works.
    @Test func readsWhatClaudeMemKnows() async throws {
        let file = home.appending(path: ".claude-mem/claude-mem.db")
        try write("", to: file)
        var database: OpaquePointer?
        sqlite3_open(file.path, &database)
        let columns = "title, subtitle, narrative, text, facts, concepts"
        let evening = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 23))).formatted(.iso8601)
        #expect(sqlite3_exec(database, """
            CREATE TABLE observations (id INTEGER PRIMARY KEY, project TEXT, created_at TEXT, \(columns));
            CREATE VIRTUAL TABLE observations_fts USING fts5(\(columns), content='observations', content_rowid='id');
            INSERT INTO observations VALUES (1, 'shop', '\(evening)', 'Neon is the database of the shop', '', 'It runs on the free plan.', '', '', '');
            INSERT INTO observations VALUES (2, 'shop', '2026-12-30T10:00:00Z', 'The shop has a new sign', '', 'It hangs at the door of the shop.', '', '', '');
            INSERT INTO observations_fts(observations_fts) VALUES ('rebuild');
            """, nil, nil, nil) == SQLITE_OK)
        #expect(await recall().passages(about: "Which database does the shop use?") == ["shop, 2026-12-02: Neon is the database of the shop. It runs on the free plan."])
        sqlite3_exec(database, "DROP TABLE observations_fts", nil, nil, nil)
        sqlite3_close(database)
        #expect(await recall().passages(about: "Why is the car red?").count == 2)
        #expect(await Recall(home: home.appending(path: "nobody")).passages(about: "Why is the car red?") == [])
    }

    @Test func readsAFileInPieces() {
        #expect(Recall.passages(of: "# A\n\nOne line that goes\non here.\n- First thing to be done\n\n| a | b |\n|---|---|\n| three | words | here | too |\n## B\n2026-01-02 · What was decided that day")
            == ["A: One line that goes on here.", "A: First thing to be done", "A: | three | words | here | too |", "B: 2026-01-02 · What was decided that day"])
    }
}
