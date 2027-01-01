import CoreGraphics

/// Answers "click Sign in" without a model, when exactly one thing in view has that name. In doubt there is no answer, because
/// a wrong click costs more than a short wait.
public enum ByName {
    /// The steps, as a model would write them. `isClear` when nothing else in view begins with that name, so that nobody has to
    /// wait whether more of it comes.
    static func plan(for request: String, in scene: Scene) -> (steps: String, isClear: Bool)? {
        // In a list that was cut off, the only one can be one of many.
        guard scene.isWhole, let (click, name, _) = wish(in: request) else { return nil }
        let inView = inView(scene), same = called(request, among: inView), wanted = letters(name)
        guard let one = same.min(by: { $0.element.frame.width < $1.element.frame.width }),
              // A button often lies in a link with the same name, and it does not matter which of them is clicked.
              same.allSatisfy({ $0.offset == one.offset || $0.element.frame.intersects(one.element.frame) }) else { return nil }
        // Whoever made the page has made the name, and a line of it must not become a step.
        let label = one.element.name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(40)
        let isClear = !inView.contains { letters($0.element.name).count > letters(one.element.name).count && letters($0.element.name).starts(with: wanted) }
        let notice = same.contains { mayBeFinal($0.element) } ? "careful Clicking \(label)\n" : ""
        return ("\(notice)\(click) #\(one.offset + 1)\ndone Clicked \(label)", isClear)
    }

    /// Whether so many have the name that nobody but the person can know which one is meant. Of two, a model mostly knows it.
    static func areSeveral(for request: String, in scene: Scene) -> Bool {
        var places: [CGRect] = []
        for (_, control) in called(request, among: inView(scene)) where !places.contains(where: control.frame.intersects) { places.append(control.frame) }
        return places.count > 2
    }

    /// Which of them the request calls by name, by their place in the list.
    public static func called(_ request: String, in controls: [Control]) -> Set<Int> { Set(called(request, among: Array(controls.enumerated())).map(\.offset)) }

    private static func called(_ request: String, among controls: [(offset: Int, element: Control)]) -> [(offset: Int, element: Control)] {
        guard let (_, name, kind) = wish(in: request), !letters(name).isEmpty else { return [] }
        let wanted = letters(name)
        // Only as it is written. By its sound "exit" is "accept", and "past" is "post".
        let ways: [(Control) -> Bool] = [
            // The name can have such a word in it, as in "Address box".
            { letters($0.name) == letters(name + kind) },
            { letters($0.name) == wanted && kinds[kind]?.contains($0.kind) == true },
            { letters($0.name) == wanted },
            // A number beside it changes all the time, as in "Inbox 12".
            { letters($0.name.replacing(#/\b\d[\d.,]*\b/#, with: "")) == wanted },
        ]
        return ways.lazy.map { way in controls.filter { way($0.element) } }.first { !$0.isEmpty } ?? []
    }

    /// What has come up since a list was made, and has the name. `moved` was there before, but somewhere else, and `unsure` holds what
    /// it could be.
    public enum Newcomer: Equatable { case none, one(Int), moved(Int), unsure([String]) }

    private static func distance(_ a: Control, _ b: Control) -> CGFloat { max(abs(a.frame.minX - b.frame.minX), abs(a.frame.minY - b.frame.minY)) }

    /// Which of them were not there before, by their place in the list. What has only moved is not new: of one name there are as many
    /// new ones as there are more than before.
    public static func newcomers(in controls: [Control], besides before: [Control]) -> [Int] {
        func key(_ control: Control) -> String { "\(control.kind) \(control.name)" }
        var old = Dictionary(grouping: before, by: key), fresh: [Int] = []
        for i in controls.indices {
            let name = key(controls[i])
            if let same = old[name]?.firstIndex(where: { distance($0, controls[i]) < 4 }) { old[name]!.remove(at: same) } else { fresh.append(i) }
        }
        // Each of the others has gone to the nearest place that is left.
        for (name, others) in old {
            for one in others {
                guard let moved = fresh.filter({ key(controls[$0]) == name }).min(by: { distance(controls[$0], one) < distance(controls[$1], one) }) else { break }
                fresh.removeAll { $0 == moved }
            }
        }
        return fresh
    }

    /// `one` is its place in the list. What was there before has a number, so whoever goes by the name means something new. "San Jose"
    /// is also "San Jose, CA (SJC)", when nothing else begins like that. But what sends, pays or deletes needs its whole name, because
    /// "Delete for everyone" is not "Delete".
    public static func newcomer(called name: String, in controls: [Control], besides before: [Control]) -> Newcomer {
        let text = String(letters(name)), wanted = words(name)
        guard !text.isEmpty else { return .none }
        typealias Named = (offset: Int, element: Control, words: [String])
        let named: [Named] = controls.enumerated().map { ($0.offset, $0.element, words($0.element.name)) }.filter { contains($0.words, wanted) || String(letters($0.element.name)) == text }
        let fresh = newcomers(in: named.map(\.element), besides: before.filter { old in named.contains { $0.element.name == old.name } }), new = fresh.map { named[$0] }
        func isText(_ one: Named) -> Bool { one.element.kind == "text" }
        // "Wi-Fi" is "wifi", but "1.5" is not "15".
        func isSame(_ one: Named) -> Bool { one.words == wanted || String(letters(one.element.name)) == text && !text.contains(where: \.isNumber) }
        func begins(_ one: Named) -> Bool { one.words.starts(with: wanted) && !isFinal(one.element.name) }
        // A text often lies in a row or a link of the same name, and it does not matter which of them is clicked.
        func only(_ all: [Named]) -> Named? {
            let one = all.min { $0.element.frame.width * $0.element.frame.height < $1.element.frame.width * $1.element.frame.height }
            return one.flatMap { one in all.allSatisfy { $0.element.frame.intersects(one.element.frame) } ? one : nil }
        }
        // Of two with the same name, one that says that it can be clicked counts more than a mere text. In a long text many names occur.
        let ways: [(Named) -> Bool] = [{ !isText($0) && isSame($0) }, isSame, { !isText($0) && begins($0) }, { begins($0) && $0.element.name.count < 80 },
                                       { $0.element.kind == "option" && !isFinal($0.element.name) }]
        guard var found = ways.lazy.map({ way in new.filter(way) }).first(where: { !$0.isEmpty }) else {
            let near = new.filter { $0.element.name.count < 80 }.map(\.element.name)
            guard near.isEmpty else { return .unsure(near) }
            // The 12th lies elsewhere in the next month, and so does a product once the list is sorted. Of two, nobody knows which one is
            // meant, and what sends, pays or deletes has to be new.
            let was = before.enumerated().map { ($0.offset, $0.element, words($0.element.name)) }.filter(isSame)
            guard !isFinal(name), let now = only(named.filter(isSame)), let old = only(was), distance(now.element, old.element) >= 4 else { return .none }
            return .moved(now.offset)
        }
        // Beside an open menu there can be a button of the same name, which has only come with the pointer.
        let inMenu = found.filter { ["menuitem", "option"].contains($0.element.kind) }
        if inMenu.count == 1 { found = inMenu }
        return only(found).map { .one($0.offset) } ?? .unsure(found.map(\.element.name))
    }

    /// Small and without accents, and "9:30am" in three pieces. "Don't" stays one word.
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacing(#/['’]/#, with: "").matches(of: #/[^\W\d_]+|\d+/#).map { String($0.output) }
    }

    /// Whether some words follow each other in others. "Mute" is not in "Unmute", and "save" not in "Don't save".
    private static func contains(_ all: [String], _ some: [String]) -> Bool {
        guard !some.isEmpty, all.count >= some.count else { return false }
        return (0...(all.count - some.count)).contains { start in
            all[start..<(start + some.count)].elementsEqual(some) && !all[..<start].contains { ["dont", "not", "never", "no", "without", "stop", "cancel"].contains($0) }
        }
    }

    /// Whether a name says that it sends, pays or deletes something.
    static func isFinal(_ name: String) -> Bool { name.lowercased().contains(final) }
    private static var final: Regex<Substring> {
        #/\b(?:send|submit|pay|buy|order|purchase|check ?out|book|donate|transfer|confirm|post|publish|delete|remove|erase|discard|empty|unsubscribe|sign ?out|log ?out)\b/#
    }

    private static func inView(_ scene: Scene) -> [(offset: Int, element: Control)] {
        scene.controls.enumerated().filter { _, control in scene.picture.map { !control.frame.intersection($0.area).isEmpty } ?? true }
    }

    /// Whether it is worth a look before a model is asked.
    static func isPossible(_ request: String) -> Bool { wish(in: request) != nil }

    private static let kinds: [String: Set<String>] = [
        "button": ["button", "popup"], "link": ["link"], "tab": ["tab"], "field": ["field", "search"], "box": ["field", "search", "checkbox"],
        "checkbox": ["checkbox"], "menu": ["popup", "menu", "button"],
    ]

    /// Whether a click on it may send, pay or delete something, and so is shown for a moment first. Buttons do such things under any
    /// name and in any language ("OK", "Turn in", "Enviar"), apart from a few. Links mostly lead to another page.
    static func mayBeFinal(_ control: Control) -> Bool {
        let name = control.name.lowercased()
        return switch control.kind {
        case "button", "menuitem": !harmless.contains(String(letters(name)))
        case "link": isFinal(name)
        default: false
        }
    }
    private static let harmless = Set("""
        search back forward next previous prev menu play pause mute unmute more showmore seemore loadmore readmore showless close cancel \
        home settings options edit new newtab add filter filters sort refresh reload signin login help info details expand collapse open skip \
        fullscreen zoomin zoomout copy copylink view preview today undo redo reply compose share bold italic underline showsidebar hidesidebar
        """.split(separator: " ").map(String.init))

    private static func wish(in request: String) -> (click: String, name: String, kind: String)? {
        let said = request.lowercased().replacing(#/[.,!?]+(?=\s|$)/#, with: "")
        guard let match = said.wholeMatch(of: #/(?:(?:ok|okay|now|just|please|and|then|so|hey|yes|can you|could you) )*(double[ \-]click|right[ \-]click|click|press|tap|hit|select|choose|pick)(?: on)?(?: the| that)? (.+?)(?: (button|link|tab|field|box|checkbox|menu|icon))?(?: (?:please|now|for me|thanks|thank you))*/#) else { return nil }
        let click = match.1.hasPrefix("double") ? "double" : match.1.hasPrefix("right") ? "right" : "click"
        return (click, String(match.2), match.3.map(String.init) ?? "")
    }

    static func letters(_ text: String) -> [Character] { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber } }
}
