/// An entry in the menu bar of an app. What is in it is read only when somebody asks for it.
public protocol MenuEntry {
    var title: String { get }
    /// False for what is greyed out.
    var isEnabled: Bool { get }
    /// Whether it has a tick.
    var isOn: Bool { get }
    var entries: [Self] { get }
}

/// Finds "File > Export as PDF" in a menu bar.
public enum MenuPath {
    /// Says in words what is wrong, and what there is instead, because a model does not see the menus.
    public static func find<Entry: MenuEntry>(_ path: [String], in bar: [Entry]) throws(DeskError) -> Entry {
        var entries = bar, parent: Entry?
        for (level, name) in path.enumerated() {
            guard let entry = entry(name, among: entries) else {
                // Many know what a thing is called, and not in which menu it is.
                if let found = try elsewhere(path, in: bar) { return try usable(found) }
                throw DeskError.refused("\(parent.map { "The menu \($0.title) has no" } ?? "There is no menu") \(name). There is: \(list(entries))")
            }
            guard level + 1 < path.count else { return try usable(entry) }
            (entries, parent) = (entry.entries, entry)
        }
        throw DeskError.refused("There is: \(list(bar))")
    }

    private static func usable<Entry: MenuEntry>(_ entry: Entry) throws(DeskError) -> Entry {
        let inside = entry.entries
        guard inside.isEmpty else { throw DeskError.refused("\(entry.title) is a menu, and in it is: \(list(inside))") }
        guard entry.isEnabled else { throw DeskError.refused("\(entry.title) is greyed out now.") }
        return entry
    }

    /// The whole name counts more than its beginning, and one that can be used more than one that is greyed out.
    private static func entry<Entry: MenuEntry>(_ name: String, among entries: [Entry]) -> Entry? {
        let wanted = ByName.letters(name)
        guard !wanted.isEmpty else { return nil }
        let same = entries.filter { ByName.letters($0.title) == wanted }
        if let one = same.first(where: \.isEnabled) ?? same.first { return one }
        // "Delete" in the Finder is not "Delete Immediately…", which macOS lists too, although it is only there with a key held.
        let longer = entries.filter { ByName.words($0.title).starts(with: ByName.words(name)) && !ByName.isFinal($0.title) }
        return longer.count == 1 ? longer[0] : nil
    }

    /// What these hold are apps, documents, pages and windows, which can have the name of any command.
    private static let withoutCommands: Set = ["apple", "recentitems", "openrecent", "openwith", "alwaysopenwith", "history", "bookmarks", "favorites", "window", "tab", "profiles", "services"]

    /// The only one of that name, or the only one in a menu of the name that was given.
    private static func elsewhere<Entry: MenuEntry>(_ path: [String], in bar: [Entry]) throws(DeskError) -> Entry? {
        guard let wanted = path.last.map(ByName.letters), !wanted.isEmpty else { return nil }
        var queue: [(entry: Entry, path: [String])] = bar.map { ($0, [$0.title]) }, next = 0, found: [(entry: Entry, path: [String])] = []
        while next < queue.count {
            let one = queue[next]
            next += 1
            if ByName.letters(one.entry.title) == wanted {
                // The same command can be there twice, for two states of the app.
                if let i = found.firstIndex(where: { $0.path == one.path }) { if one.entry.isEnabled { found[i] = one } } else { found.append(one) }
            }
            guard !withoutCommands.contains(String(ByName.letters(one.entry.title))) else { continue }
            queue += one.entry.entries.map { ($0, one.path + [$0.title]) }
        }
        if path.count > 1 {
            let parent = ByName.letters(path[path.count - 2]), there = found.filter { $0.path.dropLast().last.map(ByName.letters) == parent }
            if there.count == 1 { return there[0].entry }
        }
        // In another menu, what deletes or sends can be about something else.
        guard let one = found.first, found.count > 1 || path.count > 1 && ByName.isFinal(one.entry.title) else { return found.first?.entry }
        throw DeskError.refused("It is \(found.count > 1 ? "there more than once" : "in another menu"): \(found.prefix(8).map { $0.path.joined(separator: " > ") }.joined(separator: "; "))")
    }

    private static func list<Entry: MenuEntry>(_ entries: [Entry]) -> String {
        let named = entries.filter { !$0.title.isEmpty }.map { $0.title.prefix(40) + ($0.isOn ? " (on)" : "") }
        return named.prefix(60).joined(separator: ", ") + (named.count > 60 ? " and more" : "")
    }
}
