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

    /// What has come up since a list was made, and has the name. "San Jose" is also "San Jose, CA (SJC)", when nothing else begins like that.
    public enum Newcomer: Equatable { case none, one(Int), several([String]) }

    /// Which of them were not there before, by their place in the list.
    public static func newcomers(in controls: [Control], besides before: [Control]) -> [Int] {
        controls.indices.filter { i in
            !before.contains { $0.name == controls[i].name && $0.kind == controls[i].kind && abs($0.frame.minX - controls[i].frame.minX) < 4 && abs($0.frame.minY - controls[i].frame.minY) < 4 }
        }
    }

    /// `one` is its place in the list. What was there before has a number, so whoever goes by the name means something new.
    public static func newcomer(called name: String, in controls: [Control], besides before: [Control]) -> Newcomer {
        let wanted = letters(name), text = String(wanted)
        guard !wanted.isEmpty else { return .none }
        // Of two with the same name, one that says that it can be clicked counts more than a mere text. In a long text many names occur.
        typealias Named = (offset: Int, element: Control, letters: String)
        func isText(_ one: Named) -> Bool { one.element.kind == "text" }
        let ways: [(Named) -> Bool] = [{ !isText($0) && $0.letters == text }, { $0.letters == text }, { !isText($0) && $0.letters.hasPrefix(text) },
                                       { $0.letters.hasPrefix(text) && $0.letters.count < 80 }, { !isText($0) && $0.letters.contains(text) }]
        let named: [Named] = controls.enumerated().map { ($0.offset, $0.element, String(letters($0.element.name))) }.filter { $0.letters.contains(text) }
        let fresh = newcomers(in: named.map(\.element), besides: before), new = fresh.map { named[$0] }
        guard var found = ways.lazy.map({ way in new.filter(way) }).first(where: { !$0.isEmpty }) else { return .none }
        // Beside an open menu there can be a button of the same name, which has only come with the pointer.
        let inMenu = found.filter { ["menuitem", "option"].contains($0.element.kind) }
        if inMenu.count == 1 { found = inMenu }
        // A text often lies in a row or a link of the same name, and it does not matter which of them is clicked.
        let one = found.min { $0.element.frame.width * $0.element.frame.height < $1.element.frame.width * $1.element.frame.height }!
        return found.allSatisfy { $0.element.frame.intersects(one.element.frame) } ? .one(one.offset) : .several(found.map(\.element.name))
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
        case "link": name.contains(#/\b(?:send|submit|pay|buy|order|purchase|check ?out|book|donate|transfer|confirm|post|publish|delete|remove|erase|discard|empty|unsubscribe|sign ?out|log ?out)\b/#)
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

    static func letters(_ text: String) -> [Character] { text.lowercased().filter { $0.isLetter || $0.isNumber } }
}
