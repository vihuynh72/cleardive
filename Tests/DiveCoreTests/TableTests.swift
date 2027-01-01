import Foundation
import Testing
@testable import DiveCore

@Suite struct TableTests {
    private func counts(_ text: String) -> [String] { Table(text)?.counts ?? ["no table"] }

    @Test func readsWhatASheetCopies() {
        // Empty rows and columns at the end are left out, and a cell of several lines stands in quotes.
        #expect(Table("\tNote\t\n\t\t\nFood\t\"Two\nlines, \"\"here\"\"\"\t\n\t\t\n")?.lines == ["1 |  | Note", "2 |  | ", "3 | Food | Two lines, \"here\""])
        #expect(Table("A text\nof two lines") == nil && Table("File\tEdit\nand then a text") == nil && Table("One\tline") == nil)
    }

    @Test func addsUpEachColumn() {
        #expect(counts("Item\tPlanned\tSpent\tDay\nVenue\t$1,200.50\t1000\t3/4/2027\nFood\t300\t(50)\t3/5/2027\nPrizes\t99.5\t-\t3/6/2027")
            == ["B (Planned): total 1600, average 533.33, from 99.5 to 1200.5, 3 numbers", "C (Spent): total 950, average 475, from -50 to 1000, 2 numbers"])
        // What repeats is counted, and without a name over it the column has only its letter.
        #expect(counts("Ana\tJunior\nBo\tSenior\nCy\tJunior\nDi\tSenior\nEd\tJunior") == ["B: Junior 3, Senior 2"])
    }

    /// A row of totals would count everything twice, and three numbers can fit by chance.
    @Test(arguments: [("A\t10\nB\t20\nTotal\t30", "30, average 15"), ("A\t10\nB\t20\nC\t12\n\t42", "42, average 14"), ("A\t1\nB\t2\nC\t3", "6, average 2"), ("10\t1\n20\t2\n30\t3", "60, average 20"),
                      ("A\t10\nB\t20\n\t12", "42, average 14"), ("Total Wine\t10\nB\t20", "30, average 15")])
    func leavesOutTheTotals(rows: String, total: String) { #expect(counts(rows).first { $0.contains("total") }?.contains("total \(total)") == true, "\(counts(rows))") }

    @Test(arguments: [("1,234", 1234), ("-5", -5), ("-$5", -5), ("$-5", -5), ("(45)", -45), ("1,5", 1.5), ("12 %", 12), ("€ 12.50", 12.5), (".5", 0.5), ("−3", -3), ("3/4", nil), ("9:30", nil), ("4. Senior", nil),
                      ("", nil), ("-", nil), ("1,2345", nil), ("408 555 0199", nil), ("2027-03-04", nil)] as [(String, Decimal?)])
    func knowsANumber(cell: String, number: Decimal?) { #expect(Table.number(cell) == number) }
}
