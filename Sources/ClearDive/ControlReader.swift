// Adapted from OsmoDive, Sources/Dive/Screen.swift (MIT, Copyright (c) 2026 Shrey Vaughn).
// Changed: only the reading of one window is kept. What is outside the window or its page is skipped sooner,
// tabs and sliders are listed, and a control without a name of its own is named by the text inside it.
import AppKit
import ApplicationServices
import DiveCore

/// Lists what can be clicked in the window in front, and what its fields hold. What is in a password field is never read.
actor ControlReader {
    struct Reading: Sendable {
        /// The title of the window.
        let title: String
        let controls: [Control]
        /// False when the time was up before everything was read.
        let isComplete: Bool
        let time: Duration
    }

    private static let kinds = [
        kAXButtonRole: "button", kAXCheckBoxRole: "checkbox", kAXRadioButtonRole: "radio", "AXLink": "link",
        kAXPopUpButtonRole: "popup", kAXMenuButtonRole: "menu", kAXMenuItemRole: "menuitem", kAXSliderRole: "slider",
        kAXTextFieldRole: "field", kAXTextAreaRole: "field", kAXComboBoxRole: "field", kAXRowRole: "row",
        kAXDisclosureTriangleRole: "disclosure",
    ]
    private static let subkinds = [
        kAXSecureTextFieldSubrole: "password", kAXSearchFieldSubrole: "search", "AXTabButton": "tab",
        kAXSwitchSubrole: "switch", kAXToggleSubrole: "switch",
    ]
    /// macOS describes these in a whole sentence, or not at all.
    private static let windowButtons = [
        kAXCloseButtonSubrole: "close window", kAXMinimizeButtonSubrole: "minimize window",
        kAXZoomButtonSubrole: "full screen", kAXFullScreenButtonSubrole: "full screen",
    ]
    private static let keys = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute,
        kAXEnabledAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute,
    ]
    /// Browsers and apps built on them list their page only after they were asked once.
    private var asked: Set<pid_t> = []
    /// Those of the last reading, in the same order.
    private var elements: [AXUIElement] = []

    /// Nil when the app has no window or does not answer.
    func read(_ pid: pid_t, within budget: Duration = .milliseconds(300)) -> Reading? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        wake(pid)
        let start = ContinuousClock.now
        guard let window = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute),
              let frame = rect(values(of: window, [kAXPositionAttribute, kAXSizeAttribute])[...]) else { return nil }

        elements = []
        // Level by level, so that a time limit cuts off the deepest parts and not half of the window.
        var queue: [(node: AXUIElement, visible: CGRect)] = [(window, frame)]
        var controls: [Control] = [], next = 0
        while next < queue.count, start.duration(to: .now) < budget {
            let (node, visible) = queue[next]
            next += 1
            let v = values(of: node, Self.keys)
            guard let role = v[0] as? String else { continue }
            let box = rect(v[2...3])
            var inside = visible
            if let box, box.width > 0, box.height > 0 {
                guard box.intersects(visible) else { continue }
                // Whatever has scrolled out of a page or a list cannot be clicked.
                if role == kAXScrollAreaRole || role == "AXWebArea" { inside = box.intersection(visible) }
            }
            if let kind = (v[1] as? String).flatMap({ Self.subkinds[$0] }) ?? Self.kinds[role],
               let box, box.width > 2, box.height > 2, v[5] as? Bool != false {
                controls.append(Control(kind: kind, name: name(v, kind: kind), frame: box,
                                        text: ["field", "search"].contains(kind) ? text(of: node) : nil))
                elements.append(node)
            }
            if role == kAXStaticTextRole || role == kAXTextFieldRole || role == kAXTextAreaRole { continue }
            var children = v[4] as? [AXUIElement] ?? []
            if role == kAXTableRole || role == kAXOutlineRole, let rows = copy(node, kAXVisibleRowsAttribute) as? [AXUIElement] {
                children = rows
            }
            queue += children.prefix(500).map { ($0, inside) }
        }
        return Reading(title: copy(window, kAXTitleAttribute) as? String ?? "", controls: controls,
                       isComplete: next == queue.count, time: start.duration(to: .now))
    }

    /// Asks an app for its page before anybody needs it, because a browser takes about two seconds the first time.
    func wake(_ pid: pid_t) {
        guard asked.insert(pid).inserted else { return }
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
        var range = CFRange()
        guard let focus = element(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute),
              let value = copy(focus, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cfRange, &range) else { return false }
        return range.length > 0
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
        if let name = (v[1] as? String).flatMap({ Self.windowButtons[$0] }) { return name }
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
