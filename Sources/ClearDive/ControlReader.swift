// Adapted from OsmoDive, Sources/Dive/Screen.swift (MIT, Copyright (c) 2026 Shrey Vaughn).
// Changed: only the reading of one window is kept. What is outside the window or its page is skipped sooner,
// tabs and sliders are listed, and a control without a name of its own is named by the text inside it.
import AppKit
import ApplicationServices
import DiveCore

/// Lists what can be clicked in the window in front, and what its fields hold. What is in a password field is never read.
actor ControlReader: TextPlace {
    struct Reading: Sendable {
        /// The title of the window.
        let title: String
        let controls: [Control]
        /// The text that is selected where the keyboard is.
        let selection: String
        /// False when the time was up before everything was read.
        let isComplete: Bool
        let time: Duration
    }

    private static let kinds = [
        kAXButtonRole: "button", kAXCheckBoxRole: "checkbox", kAXRadioButtonRole: "radio", "AXLink": "link",
        kAXPopUpButtonRole: "popup", kAXMenuButtonRole: "menu", kAXMenuItemRole: "menuitem", kAXSliderRole: "slider",
        kAXTextFieldRole: "field", kAXTextAreaRole: "field", kAXComboBoxRole: "field", kAXRowRole: "row",
        kAXDisclosureTriangleRole: "disclosure", kAXColorWellRole: "color",
        // The first is Safari's, and that of macOS itself. The others are Chrome's.
        "AXDateTimeArea": "date", "AXDateField": "date", "AXTimeField": "time",
    ]
    private static let subkinds = [
        kAXSecureTextFieldSubrole: "password", kAXSearchFieldSubrole: "search", "AXTabButton": "tab",
        kAXSwitchSubrole: "switch", kAXToggleSubrole: "switch",
    ]
    /// macOS describes these in a whole sentence, or not at all.
    private static let buttonNames = [
        kAXCloseButtonSubrole: "close window", kAXMinimizeButtonSubrole: "minimize window",
        kAXZoomButtonSubrole: "full screen", kAXFullScreenButtonSubrole: "full screen",
        kAXIncrementArrowSubrole: "increase", kAXDecrementArrowSubrole: "decrease",
    ]
    private static let keys = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute,
        kAXEnabledAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute,
    ]
    /// Letters would be shortcuts there, or choose something in a list.
    private static let takesNoText: Set = [
        kAXWindowRole, kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole, kAXMenuRole, kAXMenuItemRole,
        kAXMenuBarRole, kAXMenuBarItemRole, kAXTableRole, kAXOutlineRole, kAXListRole, kAXBrowserRole, kAXRowRole, kAXStaticTextRole, kAXImageRole,
        kAXSliderRole, kAXToolbarRole, kAXTabGroupRole, kAXDisclosureTriangleRole, "AXLink", "AXWebArea",
    ]
    /// Browsers and apps built on them list their page only after they were asked once.
    private var asked: [pid_t: ContinuousClock.Instant] = [:]
    /// Those of the last reading, in the same order.
    private var elements: [AXUIElement] = []
    /// In what each of them lies, two steps up, and what lies out of view there. Only of a reading with texts.
    private var homes: [[Int]] = [], outside: [(node: AXUIElement, home: Int)] = []
    /// The field that was found last.
    private var focus: AXUIElement?

    /// An app that hangs must not hold up everything else. What is set for the element of an app counts only for that one.
    init() { AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1) }

    /// Nil when the app has no window or does not answer. With texts, whatever is written there is listed too, for who looks for a
    /// choice on a page that does not say what can be clicked.
    func read(_ pid: pid_t, within budget: Duration = .milliseconds(300), withTexts: Bool = false) -> Reading? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        wake(pid)
        let start = ContinuousClock.now
        guard let window = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute),
              let frame = rect(values(of: window, [kAXPositionAttribute, kAXSizeAttribute])[...]) else { return nil }

        (elements, homes, outside) = ([], [], [])
        // Level by level, so that a time limit cuts off the deepest parts and not half of the window.
        var queue: [(node: AXUIElement, visible: CGRect, isPage: Bool, isField: Bool, homes: [Int])] = [(window, frame, false, false, [])]
        var controls: [Control] = [], next = 0
        while next < queue.count, start.duration(to: .now) < budget {
            var (node, visible, isPage, isField, home) = queue[next]
            next += 1
            let v = values(of: node, Self.keys)
            guard let role = v[0] as? String else { continue }
            let box = rect(v[2...3])
            var inside = visible
            if let box, box.width > 0, box.height > 0 {
                // A menu lies above the window, and can reach over its edge.
                if role == kAXMenuRole, !isPage { (visible, inside) = (box, box) }
                guard box.intersects(visible) else {
                    if withTexts, let home = home.last { outside.append((node, home)) }
                    continue
                }
                // Whatever has scrolled out of a page or a list cannot be clicked.
                if role == kAXScrollAreaRole || role == "AXWebArea" { inside = box.intersection(visible) }
            }
            let hasName = [v[6], v[7]].contains { ($0 as? String)?.trimmed.isEmpty == false }
            let kind: String? = switch role {
            // To macOS a choice in the list of a page is a text, only that it has a title. In a table on a page, what has a name of its
            // own can be clicked, such as a mail or the day of a calendar. The rest is only there for the layout.
            case kAXStaticTextRole: isPage && hasName ? "option" : withTexts && !isField ? "text" : nil
            case kAXCellRole: isPage && hasName ? "cell" : nil
            case kAXRowRole where isPage && !hasName: nil
            default: (v[1] as? String).flatMap { Self.subkinds[$0] } ?? Self.kinds[role]
            }
            if let kind, let box, box.width > 2, box.height > 2, v[5] as? Bool != false {
                var name = kind == "text" ? (copy(node, kAXValueAttribute) as? String ?? "").trimmed : name(v, kind: kind)
                // Its name can stand beside it, as in System Settings.
                if name.isEmpty, let label = element(node, kAXTitleUIElementAttribute) {
                    name = String(([kAXValueAttribute, kAXTitleAttribute].lazy.compactMap { self.copy(label, $0) as? String }.first { !$0.trimmed.isEmpty } ?? "").trimmed.prefix(120))
                }
                let hint = (v[8] as? String)?.trimmed ?? ""
                // Of a popup it is the choice that it shows.
                controls.append(Control(kind: kind, name: name, frame: box, text: ["field", "search", "popup"].contains(kind) ? text(of: node) : nil,
                                        hint: hint.isEmpty || hint == name ? nil : String(hint.prefix(60))))
                elements.append(node)
                homes.append(home)
            }
            if role == kAXStaticTextRole || role == kAXTextFieldRole || role == kAXTextAreaRole { continue }
            var children = v[4] as? [AXUIElement] ?? []
            if role == kAXTableRole || role == kAXOutlineRole, let rows = copy(node, kAXVisibleRowsAttribute) as? [AXUIElement] {
                children = rows
            }
            (isPage, isField) = (isPage || role == "AXWebArea", isField || ["field", "search", "popup"].contains(kind))
            home = home.suffix(1) + [next]
            queue += children.prefix(500).map { ($0, inside, isPage, isField, home) }
        }
        return Reading(title: copy(window, kAXTitleAttribute) as? String ?? "", controls: controls, selection: selectedText(in: app),
                       isComplete: next == queue.count, time: start.duration(to: .now))
    }

    // MARK: Long lists

    /// What lies out of the window beside some controls of the last reading, as the rest of a long list of choices does, and the part of
    /// that list that can be seen.
    func hidden(beside numbers: [Int]) -> [(control: Control, list: CGRect)] {
        // Also where nothing of a list can be seen, because to find that out again for each of its entries would take seconds.
        var lists: [Int: CGRect?] = [:]
        let end = ContinuousClock.now + .milliseconds(200)
        return outside.prefix(600).compactMap { node, home in
            guard .now < end else { return nil }
            if lists[home] == nil { lists[home] = .some(seen(of: home, among: numbers)) }
            guard let list = lists[home] ?? nil else { return nil }
            let v = values(of: node, Self.keys)
            guard let box = rect(v[2...3]), box.width > 2, box.height > 2 else { return nil }
            let text = v[0] as? String == kAXStaticTextRole ? copy(node, kAXValueAttribute) as? String : nil
            let name = [text?.trimmed, name(v, kind: "option")].compactMap { $0 }.first { !$0.isEmpty } ?? ""
            return (Control(kind: "option", name: name, frame: box), list)
        }
    }

    /// The part that can be seen of the list in which a control lies, when the control itself cannot. A list on a page can be cut off
    /// without a word, and a click on what lies below its edge would reach something else.
    func list(hiding number: Int) -> CGRect? {
        guard !isOnTop(number), let home = homes[number].last else { return nil }
        return [home, homes[number].first!].lazy.compactMap { self.seen(of: $0, among: Array(self.elements.indices)) }.first
    }

    private func seen(of home: Int, among numbers: [Int]) -> CGRect? {
        let boxes = numbers.filter { homes.indices.contains($0) && homes[$0].contains(home) }.prefix(60).compactMap { isOnTop($0) ? frame(of: $0 + 1) : nil }
        return boxes.isEmpty ? nil : boxes.reduce(.null) { $0.union($1) }
    }

    /// Whether a click in the middle of a control of the last reading would reach it. Also when nobody knows: with another app in
    /// front at that place, macOS names only the window or the menu bar.
    private func isOnTop(_ number: Int) -> Bool {
        var pid: pid_t = 0, hit: AXUIElement?
        guard elements.indices.contains(number), let box = frame(of: number + 1), AXUIElementGetPid(elements[number], &pid) == .success,
              AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(pid), Float(box.midX), Float(box.midY), &hit) == .success, let hit,
              let role = copy(hit, kAXRoleAttribute) as? String, ![kAXMenuBarRole, kAXWindowRole, kAXApplicationRole].contains(role) else { return true }
        // What is hit can be a part of it. Or it is the text in something small that is hit as a whole.
        var node = hit
        for _ in 0..<5 {
            if CFEqual(node, elements[number]) { return true }
            guard let parent = element(node, kAXParentAttribute) else { break }
            node = parent
        }
        guard let parent = element(elements[number], kAXParentAttribute), CFEqual(parent, hit),
              let around = rect(values(of: hit, [kAXPositionAttribute, kAXSizeAttribute])[...]) else { return false }
        return around.height < box.height * 3
    }

    private struct MenuItem: MenuEntry {
        let node: AXUIElement, title: String, isEnabled: Bool, isOn: Bool
        let inside: (AXUIElement) -> [MenuItem]
        var entries: [MenuItem] { inside(node) }
    }

    /// Takes something from the menu bar of an app, without opening it on the screen. To find it can take a moment, in which the person
    /// can say stop, so `isWanted` is asked right before.
    func choose(_ path: [String], in pid: pid_t, while isWanted: @Sendable () -> Bool = { true }) throws {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let bar = element(app, kAXMenuBarAttribute) else { throw DeskError.refused("This app has no menu bar.") }
        let item = try MenuPath.find(path, in: items(in: bar))
        // Whatever opens a dialog may answer only when that is closed again.
        AXUIElementSetMessagingTimeout(item.node, 0.3)
        guard isWanted() else { return }
        let answer = AXUIElementPerformAction(item.node, kAXPressAction as CFString)
        guard answer == .success || answer == .cannotComplete else { throw DeskError.refused("\(item.title) cannot be chosen now.") }
    }

    /// Of the menu bar, or of an entry that is a menu itself.
    private func items(in node: AXUIElement) -> [MenuItem] {
        var children = copy(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
        if children.count == 1, copy(children[0], kAXRoleAttribute) as? String == kAXMenuRole { children = copy(children[0], kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        return children.map { child in
            let v = values(of: child, [kAXTitleAttribute, kAXEnabledAttribute])
            return MenuItem(node: child, title: v[0] as? String ?? "", isEnabled: v[1] as? Bool != false,
                            isOn: (copy(child, kAXMenuItemMarkCharAttribute) as? String)?.isEmpty == false, inside: items)
        }
    }

    /// Everything that is written on the page or in the document of an app, also what is not in view. A browser has it in a
    /// few hundredths of a second, however long it is.
    func wholeText(_ pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid), start = ContinuousClock.now
        AXUIElementSetMessagingTimeout(app, 1)
        guard let window = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute) else { return nil }
        var queue = [window], next = 0, documents: [String] = [], labels: [String] = []
        while next < queue.count, start.duration(to: .now) < .milliseconds(600) {
            let node = queue[next]
            next += 1
            let v = values(of: node, [kAXRoleAttribute, kAXSubroleAttribute, kAXChildrenAttribute])
            switch v[0] as? String {
            case "AXWebArea":
                var range: CFTypeRef?
                AXUIElementCopyParameterizedAttributeValue(node, "AXTextMarkerRangeForUIElement" as CFString, node, &range)
                if let range, let text = text(between: range, in: node) { return text }
            case kAXTextAreaRole: (copy(node, kAXValueAttribute) as? String).map { documents.append($0) }
            case kAXStaticTextRole: (copy(node, kAXValueAttribute) as? String).map { labels.append($0) }
            default: break
            }
            queue += v[2] as? [AXUIElement] ?? []
        }
        // A document counts more than the labels around it. Word has a text for each page.
        let document = documents.joined(separator: "\n")
        return document.isEmpty ? labels.joined(separator: "\n") : document
    }

    /// The address of the page in front.
    func address(_ pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid), start = ContinuousClock.now
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let window = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute) else { return nil }
        var queue = [window], next = 0
        while next < queue.count, start.duration(to: .now) < .milliseconds(300) {
            let v = values(of: queue[next], [kAXRoleAttribute, kAXURLAttribute, kAXChildrenAttribute])
            if v[0] as? String == "AXWebArea" { return (v[1] as? URL)?.absoluteString }
            queue += v[2] as? [AXUIElement] ?? []
            next += 1
        }
        return nil
    }

    /// On a page it goes from mark to mark, and elsewhere the field knows it.
    private func selectedText(in app: AXUIElement) -> String {
        guard let focus = element(app, kAXFocusedUIElementAttribute), copy(focus, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else { return "" }
        if let text = copy(focus, kAXSelectedTextAttribute) as? String, !text.isEmpty { return text }
        return copy(focus, "AXSelectedTextMarkerRange").flatMap { text(between: $0, in: focus) } ?? ""
    }

    private func text(between marks: CFTypeRef, in page: AXUIElement) -> String? {
        var text: CFTypeRef?
        AXUIElementCopyParameterizedAttributeValue(page, "AXStringForTextMarkerRange" as CFString, marks, &text)
        return text as? String
    }

    /// Asks an app for its page before anybody needs it, because a browser takes about two seconds the first time.
    func wake(_ pid: pid_t) {
        guard asked[pid] == nil else { return }
        asked[pid] = .now
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    /// Where a control of the last reading is now, counted from 1. Nil when it has gone.
    func frame(of number: Int) -> CGRect? {
        guard elements.indices.contains(number - 1) else { return nil }
        let frame = rect(values(of: elements[number - 1], [kAXPositionAttribute, kAXSizeAttribute])[...])
        return frame.flatMap { $0.width > 2 && $0.height > 2 ? $0 : nil }
    }

    /// Whether a field of the last reading, counted from 1, has nothing in it now.
    func isEmpty(_ number: Int) -> Bool {
        elements.indices.contains(number - 1) && text(of: elements[number - 1])?.isEmpty == true
    }

    /// Whether some text is selected where the keyboard is.
    func hasSelection(_ pid: pid_t) -> Bool {
        element(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute).flatMap(selection)?.length ?? 0 > 0
    }

    /// The field of the app in front that has the keyboard. Nil when there is none that takes text.
    func field() -> Scribe.Field? {
        focus = nil
        guard let app = NSWorkspace.shared.frontmostApplication,
              !Capture.staysOut(app.processIdentifier, app.bundleIdentifier ?? "") else { return nil }
        wake(app.processIdentifier)
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.25)
        guard let focus = self.element(element, kAXFocusedUIElementAttribute) else {
            // Some apps draw everything themselves and tell nothing. Others need a moment after they were asked for the first time.
            let time = asked[app.processIdentifier]?.duration(to: .now) ?? .zero
            return time < .seconds(3) ? nil : Scribe.Field(newLine: Dictation.newLine(in: app.bundleIdentifier ?? "", title: ""))
        }
        let role = copy(focus, kAXRoleAttribute) as? String ?? "", subrole = copy(focus, kAXSubroleAttribute) as? String
        let isText = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) || copy(focus, "AXEditableAncestor") != nil
        let classes = copy(focus, "AXDOMClassList") as? [String]
        // Word and others have another name for their page. In a browser everything has its right one.
        guard subrole != kAXSecureTextFieldSubrole, isText || !Self.takesNoText.contains(role) && classes == nil else { return nil }
        self.focus = focus
        let title = self.element(element, kAXFocusedWindowAttribute).flatMap { copy($0, kAXTitleAttribute) as? String }
        return Scribe.Field(before: before(focus), newLine: Dictation.newLine(in: app.bundleIdentifier ?? "", title: title ?? "", classes: classes ?? []))
    }

    func select(_ text: String, before kept: String) async -> Bool {
        guard let focus, let caret = selection(in: focus), caret.length == 0 else { return false }
        let all = text + kept, start = caret.location - all.utf16.count
        guard stands(all, at: start, in: focus) else { return false }
        return await select(CFRange(location: start, length: text.utf16.count), in: focus)
    }

    func skip(_ kept: String, after text: String) async -> Bool {
        guard let focus else { return false }
        // An app gets to the keys when it has time.
        for _ in 0..<60 {
            if let caret = selection(in: focus), caret.length == 0, stands(text + kept, at: caret.location - text.utf16.count, in: focus) {
                return await select(CFRange(location: caret.location + kept.utf16.count, length: 0), in: focus)
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    func text() -> String? {
        guard let focus, (copy(focus, kAXNumberOfCharactersAttribute) as? Int) ?? 0 < 20_000 else { return nil }
        return copy(focus, kAXValueAttribute) as? String
    }

    private func select(_ range: CFRange, in field: AXUIElement) async -> Bool {
        var range = range
        guard let value = AXValueCreate(.cfRange, &range),
              AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, value) == .success else { return false }
        for _ in 0..<40 {
            if let now = selection(in: field), now.location == range.location, now.length == range.length { return true }
            try? await Task.sleep(for: .milliseconds(3))
        }
        return false
    }

    private func stands(_ text: String, at start: Int, in field: AXUIElement) -> Bool {
        start >= 0 && self.text(from: start, count: text.utf16.count, in: field).map { DictatedText.areSame($0, text) } == true
    }

    /// The last letters in front of the caret.
    private func before(_ field: AXUIElement) -> String? {
        guard let caret = selection(in: field) else { return nil }
        let start = max(0, caret.location - 1000)
        return text(from: start, count: caret.location - start, in: field)
    }

    private func text(from start: Int, count: Int, in field: AXUIElement) -> String? {
        var range = CFRange(location: start, length: count), out: CFTypeRef?
        if let wanted = AXValueCreate(.cfRange, &range),
           AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString, wanted, &out) == .success,
           let text = out as? String { return text }
        guard let all = copy(field, kAXValueAttribute) as? NSString, start + count <= all.length else { return nil }
        return all.substring(with: NSRange(location: start, length: count))
    }

    /// Where the caret is, or what is selected.
    private func selection(in field: AXUIElement) -> CFRange? {
        var range = CFRange()
        guard let value = copy(field, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return range
    }

    // MARK: - Names

    /// The beginning of what a field holds. Nil when it does not say.
    private func text(of field: AXUIElement) -> String? {
        let length = (copy(field, kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue
        if length == 0 { return "" }
        // A long document would take a while to come over.
        if let length, length > 2000 { return "a long text" }
        return (copy(field, kAXValueAttribute) as? String).map { String($0.prefix(80)) }
    }

    private func name(_ v: [AnyObject?], kind: String) -> String {
        if let name = (v[1] as? String).flatMap({ Self.buttonNames[$0] }) { return name }
        let isField = ["field", "password", "search"].contains(kind)
        let own = [v[6], v[7], isField ? v[8] : nil, v[9]].lazy.compactMap { $0 as? String }.first { !$0.trimmed.isEmpty }
        // The text inside a field is what somebody typed, and no name.
        var steps = isField ? 0 : 8
        return String((own ?? text(in: v[4] as? [AXUIElement] ?? [], steps: &steps)).trimmed.prefix(120))
    }

    private func text(in nodes: [AXUIElement], steps: inout Int) -> String {
        for node in nodes where steps > 0 {
            steps -= 1
            let v = values(of: node, [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXChildrenAttribute])
            let written = v[0] as? String == kAXStaticTextRole ? copy(node, kAXValueAttribute) : nil
            if let own = [written, v[1], v[2]].lazy.compactMap({ $0 as? String }).first(where: { !$0.trimmed.isEmpty }) { return own }
            let deeper = text(in: v[3] as? [AXUIElement] ?? [], steps: &steps)
            if !deeper.isEmpty { return deeper }
        }
        return ""
    }

    // MARK: - Single answers

    /// All in one request, because every request is a trip to the other app.
    private func values(of node: AXUIElement, _ keys: [String]) -> [AnyObject?] {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(node, keys as CFArray, [], &out) == .success,
              let values = out as? [AnyObject], values.count == keys.count else { return Array(repeating: nil, count: keys.count) }
        return values
    }

    private func copy(_ node: AXUIElement, _ key: String) -> AnyObject? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(node, key as CFString, &out) == .success ? out : nil
    }

    private func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
        guard let value = copy(node, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func rect(_ v: ArraySlice<AnyObject?>) -> CGRect? {
        guard let a = v.first ?? nil, let b = v.last ?? nil,
              CFGetTypeID(a) == AXValueGetTypeID(), CFGetTypeID(b) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(a as! AXValue, .cgPoint, &origin), AXValueGetValue(b as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
