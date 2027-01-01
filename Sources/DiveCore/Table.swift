import Foundation

/// A table as apps copy it: a line for each row, and a Tab between two cells. What can be counted in it is counted here, because a model
/// adds up hundreds of rows wrongly.
struct Table {
    /// As the sheet numbers them, without the empty ones at the end.
    let rows: [[String]]

    /// Nil for any other text.
    init?(_ text: String) {
        // A cell of several lines stands in quotes.
        let flat = text.replacing(#/(^|[\t\n])"((?:[^"]|"")*)"(?=[\t\n]|$)/#) { "\($0.output.1)\($0.output.2.replacing("\"\"", with: "\"").replacing(#/\s+/#, with: " "))" }
        var cells = flat.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
            line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        if cells.last == [""] { cells.removeLast() }
        guard cells.count > 1, cells[0].count > 1, cells.allSatisfy({ $0.count == cells[0].count }) else { return nil }
        while cells.last?.allSatisfy(\.isEmpty) == true { cells.removeLast() }
        let width = cells.map { ($0.lastIndex { !$0.isEmpty } ?? -1) + 1 }.max() ?? 0
        rows = cells.map { Array($0.prefix(width)) }
    }

    /// Those in the text of a page, where some lines after each other have as many Tabs.
    static func inside(_ text: String) -> [Table] {
        var tables: [Table] = [], rows: [Substring] = [], width = 0
        func end() {
            if rows.count > 2, let table = Table(rows.joined(separator: "\n")) { tables.append(table) }
            rows = []
        }
        for line in text.split(whereSeparator: \.isNewline) {
            let tabs = line.utf8.count { $0 == UInt8(ascii: "\t") }
            if tabs != width { end() }
            width = tabs
            if tabs > 0 { rows.append(line) }
        }
        end()
        return tables
    }

    /// Each row with its number, as in "12 | Rent | 800".
    var lines: [String] { rows.enumerated().map { "\($0 + 1) | \($1.joined(separator: " | "))" } }

    /// What stands in each column, as in "B (Spent): total 420, average 84, from 40 to 200, 5 numbers" or "C (Year): Junior 12, Senior 9".
    var counts: [String] {
        let head = rows.firstIndex { !$0.allSatisfy(\.isEmpty) } ?? 0
        // A row of totals would count everything twice. At the end it can be one without a word, when its number fits.
        let body = rows.dropFirst(head).filter { row in !Self.totals.contains(row.first { !$0.isEmpty }?.lowercased().trimmingCharacters(in: [":"]) ?? "") }
        let isBare = { (row: [String]) in row.allSatisfy { $0.isEmpty || Self.number($0) != nil } }, hasBareEnd = body.last.map(isBare) == true && !body.allSatisfy(isBare)
        return (rows.first ?? []).indices.compactMap { i in
            // What stands on top is the name of the column, unless it comes again below.
            let cells = body.map { $0[i] }.filter { !$0.isEmpty }, isNamed = cells.first.map { $0 == rows[head][i] && Self.number($0) == nil && !cells.dropFirst().contains($0) } == true
            let values = isNamed ? cells.dropFirst() : cells[...], title = Self.letters(i) + (isNamed ? " (\(cells[0]))" : "")
            var numbers = values.compactMap(Self.number)
            if hasBareEnd, numbers.count > 2, body.last?[i].isEmpty == false, numbers.dropLast().reduce(0, +) == numbers.last { numbers.removeLast() }
            if numbers.count > 1, numbers.count * 2 > values.count {
                let total = numbers.reduce(0, +)
                return "\(title): total \(total), average \(Self.short(total / Decimal(numbers.count))), from \(numbers.min()!) to \(numbers.max()!), \(numbers.count) numbers"
            }
            let kinds = Dictionary(grouping: values) { $0 }.mapValues(\.count)
            guard (2...12).contains(kinds.count), kinds.count * 2 <= values.count else { return nil }
            return "\(title): " + kinds.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        }
    }

    private static let totals: Set = ["total", "totals", "grand total", "subtotal", "sub-total", "sum", "average", "mean"]

    /// "$1,234.50", "(45)" and "12 %" are numbers, but dates, times and phone numbers are none. A regular expression would take seconds
    /// for a long sheet.
    static func number(_ cell: String) -> Decimal? {
        let core = cell.trimmingCharacters(in: around)
        guard core.utf8.contains(where: (48...57).contains), core.utf8.allSatisfy({ (48...57).contains($0) || $0 == UInt8(ascii: ",") || $0 == UInt8(ascii: ".") }) else { return nil }
        var parts = core.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let groups = parts[0].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        if groups.count > 1, groups[0].count < 4, groups.dropFirst().allSatisfy({ $0.count == 3 }) {
            parts[0] = groups.joined()
        } else if groups.count == 2, groups[1].count < 3 {
            // As in many countries.
            parts = groups + parts.dropFirst()
        } else if groups.count > 1 {
            return nil
        }
        guard parts.count < 3, let number = Decimal(string: parts.joined(separator: ".")) else { return nil }
        return cell.contains { "-−(".contains($0) } ? -number : number
    }
    private static let around = CharacterSet(charactersIn: " $€£¥₫%()-−")

    private static func short(_ number: Decimal) -> Decimal {
        var number = number, short = Decimal()
        NSDecimalRound(&short, &number, 2, .plain)
        return short
    }

    /// A to Z, then AA.
    private static func letters(_ i: Int) -> String { (i < 26 ? "" : letters(i / 26 - 1)) + String(UnicodeScalar(UInt8(65 + i % 26))) }
}
