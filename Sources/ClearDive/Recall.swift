import Foundation
import SQLite3

/// Finds what has been written down about something: in the person's projects, in the notes that Claude Code has taken there, and
/// in the memory of claude-mem when they use that. It takes milliseconds and happens on this Mac, so it can come with every request.
actor Recall {
    /// The end of the time that a search may take.
    private final class Deadline { var time = ContinuousClock.now }

    private let home: URL, deadline = Deadline()
    /// Everything that was read, only in memory, and the database of claude-mem.
    private var index: OpaquePointer?, other: OpaquePointer?
    private var read: [String: Date] = [:]

    init(home: URL = .homeDirectory) { self.home = home }

    deinit {
        sqlite3_close(index)
        sqlite3_close(other)
    }

    /// Reads what is new since the last time. The first time takes a tenth of a second.
    func refresh() {
        if index == nil {
            sqlite3_open(":memory:", &index)
            _ = rows("CREATE VIRTUAL TABLE passages USING fts5(text, place, day UNINDEXED, file UNINDEXED)", in: index)
        }
        if other == nil {
            let file = home.appending(path: ".claude-mem/claude-mem.db").path
            // It belongs to another program, which writes to it meanwhile.
            if sqlite3_open_v2(file, &other, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
                sqlite3_progress_handler(other, 2000, { context in
                    ContinuousClock.now > Unmanaged<Deadline>.fromOpaque(context!).takeUnretainedValue().time ? 1 : 0
                }, Unmanaged.passUnretained(deadline).toOpaque())
            } else {
                sqlite3_close(other)
                other = nil
            }
        }
        let files = files()
        _ = rows("BEGIN", in: index)
        for gone in read.keys where files[gone] == nil {
            _ = rows("DELETE FROM passages WHERE file = ?", [gone], in: index)
            read[gone] = nil
        }
        for (file, place) in files {
            let time = (try? FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date) ?? .distantPast
            guard read[file] != time, let text = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
            if read.updateValue(time, forKey: file) != nil { _ = rows("DELETE FROM passages WHERE file = ?", [file], in: index) }
            let day = time.formatted(.iso8601.year().month().day())
            for passage in Self.passages(of: text) { _ = rows("INSERT INTO passages VALUES (?, ?, ?, ?)", [passage, place, day, file], in: index) }
        }
        _ = rows("COMMIT", in: index)
    }

    /// The passages that have to do with what somebody said, the best ones first, half of them from claude-mem at most.
    /// With `isSure` only those with several of its words, because most requests have nothing to do with any note.
    func passages(about said: String, most: Int = 8, isSure: Bool = true) -> [String] {
        // A rare word says more than a common one. The rarest are enough, and more would take too long.
        let count = Double(rows("SELECT count(*) FROM passages", in: index).first?[0] ?? "") ?? 0
        let words = Self.words(in: said).map { word in
            let found = Double(rows("SELECT count(*) FROM passages WHERE passages MATCH ?", [Self.query(for: word)], in: index).first?[0] ?? "") ?? 0
            return (word: word, weight: log((count + 1) / (found + 0.5)))
        }.sorted { $0.weight > $1.weight }.prefix(6)
        guard words.count >= (isSure ? 2 : 1) else { return [] }
        let query = words.map { Self.query(for: $0.word) }.joined(separator: " OR "), all = words.reduce(0) { $0 + $1.weight }
        deadline.time = .now + .milliseconds(isSure ? 120 : 1500)
        let mine = rows("""
            SELECT place, day, text, snippet(passages, 0, '', '', '…', 48), file, bm25(passages, 1, 2) FROM passages
            WHERE passages MATCH ? ORDER BY 6 LIMIT 60
            """, [query], in: index)
        // It has gigabytes, so the texts are read only of the best ones. Otherwise it would take a second.
        let theirs = rows("""
            SELECT o.project, substr(o.created_at, 1, 10), o.title || '. ' || coalesce(o.narrative, o.subtitle, ''),
            o.title || '. ' || substr(coalesce(o.narrative, o.subtitle, ''), 1, 160), '', f.rank FROM
            (SELECT rowid, rank FROM observations_fts WHERE observations_fts MATCH ? AND rank MATCH 'bm25(4.0, 2.0, 1.0, 1.0, 1.0, 0.5)'
            ORDER BY rank LIMIT 60) f JOIN observations o ON o.id = f.rowid ORDER BY f.rank
            """, [query], in: other)
        return [mine, theirs].flatMap { rows in
            let best = -(rows.first.flatMap { Double($0[5]) } ?? -1)
            return rows.compactMap { row -> (score: Double, line: String)? in
                let text = "\(row[2]) \(row[0])".lowercased(), hits = words.filter { Self.has($0.word, text) }
                let part = hits.reduce(0) { $0 + $1.weight } / all
                guard !isSure || (hits.count > 1 && part >= 0.5) else { return nil }
                let line = "\(row[0]), \(row[1]): " + Self.withoutKeys(isSure ? row[3] : row[2]) + (isSure || row[4].isEmpty ? "" : " [\(row[4])]")
                return (part * Self.weight(of: row[1]) * -(Double(row[5]) ?? 0) / best, line)
            }.sorted { $0.score > $1.score }.prefix(most / 2).map(\.line)
        }
    }

    // MARK: - What there is to read

    /// Each file with the name of its project.
    private func files() -> [String: String] {
        let manager = FileManager.default, notes = home.appending(path: ".claude/projects")
        func texts(in folder: URL) -> [URL] {
            ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "md" }
        }
        var files: [String: String] = [:], names: [String: String] = [:]
        for project in Project.all(home: home) where !Project.isGuarded(project.folder.path, home: home) {
            let name = project.names.prefix(2).joined(separator: " = ")
            names[Project.sessions(of: project.folder.path)] = name
            let own = ["README.md", "CLAUDE.md"].map { project.folder.appending(path: $0) }.filter { manager.fileExists(atPath: $0.path) }
            for file in own + texts(in: project.folder.appending(path: "docs")) { files[file.path] = name }
        }
        for folder in (try? manager.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil)) ?? [] {
            // The list of the notes says nothing that is not in them.
            for file in texts(in: folder.appending(path: "memory")) where file.lastPathComponent != "MEMORY.md" {
                files[file.path] = names[folder.lastPathComponent] ?? folder.lastPathComponent.components(separatedBy: "-").last ?? ""
            }
        }
        return files
    }

    /// Paragraphs, entries of lists and rows of tables, each with the heading above it.
    static func passages(of text: String) -> [String] {
        var all: [String] = [], heading = "", current = ""
        func end() {
            let words = current.split(whereSeparator: \.isWhitespace)
            if words.count(where: { $0.contains(where: \.isLetter) }) >= 4 { all.append((heading.isEmpty ? "" : heading + ": ") + words.joined(separator: " ").prefix(700)) }
            current = ""
        }
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.contains(#/^(#|[-*|]|\d+\.|\d{4}-\d\d-\d\d|description:)/#) { end() }
            if line.hasPrefix("#") { heading = line.trimmingCharacters(in: ["#", " "]) } else { current += line.replacing(#/^[-*] /#, with: "") + "\n" }
        }
        end()
        return all
    }

    // MARK: - Words

    /// Those that say what something is about.
    static func words(in said: String) -> [String] {
        var seen = Set<String>()
        return said.lowercased().replacing(#/['’]\w+/#, with: "").split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count > 1 && !common.contains($0) && seen.insert($0).inserted }
    }

    private static let common = Set("""
        about after again all also am an and any are as at be because been before being but by can could did do does doing done down \
        even every few find first for from get give go going got had has have having he her here hers him his how if in into is it its just know last let like look made make many may maybe me mine more most much must my need new next no nor not \
        now of off on once one only open or other our out over own please project projects put said same say see she should show so \
        some something still such take tell than that the their them then there these they thing things think this those through time \
        to today together too two under until up us use used very want was we were what when where which while who whom whose why will \
        with work would write yes yesterday yet you your
        """.split(separator: " ").map(String.init))

    /// "Judge", "judges" and "judging" begin the same. Of a short word only these forms count, because "car" is not in "care".
    private static func forms(of word: String) -> (start: Substring, all: [String]) {
        var start = word[...]
        if let end = ["ing", "ers", "er", "ed", "es", "s"].first(where: { word.hasSuffix($0) && word.count - $0.count > 2 }) {
            start = word.dropLast(end.count)
            // "Running" comes from "run".
            if end != "s", let last = start.last, start.count > 3, start.dropLast().last == last { start.removeLast() }
        } else if word.count > 5, word.hasSuffix("e") {
            start.removeLast()
        }
        return (start, start.count > 3 ? [] : [word, String(start), start + "s"])
    }

    private static func query(for word: String) -> String {
        let forms = forms(of: word)
        return forms.all.isEmpty ? "\"\(forms.start)\"*" : forms.all.map { "\"\($0)\"" }.joined(separator: " OR ")
    }

    private static func has(_ word: String, _ text: String) -> Bool {
        let forms = forms(of: word), pattern = forms.all.isEmpty ? "\\b\(forms.start)" : "\\b(\(forms.all.joined(separator: "|")))\\b"
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    /// What is new counts more, because things change.
    private static func weight(of day: String) -> Double {
        guard let date = try? Date(day, strategy: .iso8601.year().month().day()) else { return 1 }
        return 1 + 0.2 * pow(2, date.timeIntervalSinceNow / 86_400 / 14)
    }

    /// Whatever looks like a key stays here.
    static func withoutKeys(_ text: String) -> String {
        text.replacing(#/[\w\-]*[A-Za-z0-9]{20,}[\w\-]*/#) { $0.output.contains(where: \.isNumber) ? "…" : String($0.output) }
    }

    // MARK: - SQLite

    private func rows(_ sql: String, _ values: [String] = [], in database: OpaquePointer?) -> [[String]] {
        var statement: OpaquePointer?, rows: [[String]] = []
        // Another version of the other program can have other tables.
        guard database != nil, sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        for (i, value) in values.enumerated() {
            // It makes a copy, because the text is gone before the statement is.
            sqlite3_bind_text(statement, Int32(i + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(statement)).map { sqlite3_column_text(statement, $0).map { String(cString: $0) } ?? "" })
        }
        return rows
    }
}
