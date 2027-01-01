import Testing
@testable import DiveCore

@Suite struct MenuPathTests {
    private struct Entry: MenuEntry {
        let title: String
        var isEnabled = true, isOn = false, entries: [Entry] = []
    }

    private let bar: [Entry] = [
        Entry(title: "Apple", entries: [Entry(title: "Recent Items", entries: [Entry(title: "Mail"), Entry(title: "Grid")]), Entry(title: "Restart…")]),
        Entry(title: "File", entries: [Entry(title: "New"), Entry(title: ""), Entry(title: "Export as PDF…"), Entry(title: "Eject", isEnabled: false), Entry(title: "Eject"), Entry(title: "Save", isEnabled: false), Entry(title: "Delete Immediately…"),
                                      Entry(title: "Share", entries: [Entry(title: "Mail"), Entry(title: "Date")])]),
        Entry(title: "Edit", entries: [Entry(title: "Remove Link")]),
        Entry(title: "View", entries: [Entry(title: "Grid", isOn: true), Entry(title: "Sort By", entries: [Entry(title: "Name"), Entry(title: "Date")])]),
        Entry(title: "History", entries: [Entry(title: "Pay now")]),
    ]

    @Test(arguments: [(["File", "Export as PDF"], "Export as PDF…"), (["file", "export"], "Export as PDF…"), (["View", "Sort by", "name"], "Name"), (["File", "Eject"], "Eject"),
                      (["Apple", "Restart"], "Restart…"), (["Apple", "Recent Items", "Mail"], "Mail"),
                      // In the wrong menu, or without one.
                      (["Tools", "Export as PDF..."], "Export as PDF…"), (["File", "Grid"], "Grid"), (["Share", "Mail"], "Mail"), (["Sort By", "Date"], "Date"), (["Name"], "Name")])
    func finds(path: [String], title: String) throws {
        let entry = try MenuPath.find(path, in: bar)
        #expect(entry.title == title && entry.isEnabled)
    }

    /// What it says instead is all that a model gets to know of the menus.
    @Test(arguments: [(["Tools"], "There is no menu Tools. There is: Apple, File, Edit, View, History"), (["File", "Print"], "The menu File has no Print. There is: New, Export as PDF…, Eject, Eject, Save, Delete Immediately…, Share"),
                      // macOS lists this one too, although it is only there with a key held.
                      (["File", "Delete"], "The menu File has no Delete. There is: New, Export as PDF…, Eject, Eject, Save, Delete Immediately…, Share"),
                      (["View"], "View is a menu, and in it is: Grid (on), Sort By"), (["View", "Sort By"], "Sort By is a menu, and in it is: Name, Date"), (["File", "Save"], "Save is greyed out now."),
                      // What was opened lately is no command, and of two nobody knows which is meant.
                      (["Restart"], "There is no menu Restart. There is: Apple, File, Edit, View, History"), (["Date"], "It is there more than once: File > Share > Date; View > Sort By > Date"),
                      (["File", "Remove Link"], "It is in another menu: Edit > Remove Link"),
                      (["Pay now"], "There is no menu Pay now. There is: Apple, File, Edit, View, History")])
    func saysWhatThereIs(path: [String], why: String) {
        #expect(throws: DeskError.refused(why)) { try MenuPath.find(path, in: bar) }
    }
}
