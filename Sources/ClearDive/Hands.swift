// Adapted from FlashCUA, live/mac/Sources/Live/Hands.swift (Apache-2.0, Copyright 2026 FlashCUA contributors).
// Changed: rewritten around tickets that are checked before every event, with typed actions, a second
// scroll axis, media keys and a password field check. Overlay, pointer return and held keys left out.
import AppKit
import Carbon.HIToolbox
import DiveCore
import Synchronization

/// Moves the mouse and presses keys, one action after the other on its own queue.
final class Hands: @unchecked Sendable {
    private let gate: Gate
    private let output: (CGEvent) -> Void
    private let layout: KeyboardLayout
    private let queue = DispatchQueue(label: "app.cleardive.hands", qos: .userInteractive)
    private let source = CGEventSource(stateID: .hidSystemState)

    // Only touched on the queue.
    private var ticket: Gate.Ticket
    private var pointer = CGPoint.zero
    private var heldFlags: CGEventFlags = []

    /// Tests pass an `output` of their own, so that no event reaches the Mac.
    @MainActor init(gate: Gate, output: @escaping (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }) {
        self.gate = gate
        self.output = output
        ticket = gate.ticket()
        layout = KeyboardLayout()
        // Otherwise macOS ignores the person's own mouse and keyboard for a moment after each event.
        source?.localEventsSuppressionInterval = 0
    }

    /// Returns when the action is done. Throws `ActionError.stopped` once the ticket is worthless.
    func perform(_ action: Action, ticket: Gate.Ticket) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                self.ticket = ticket
                done.resume(with: Result { try self.run(action) })
            }
        }
    }

    private func run(_ action: Action) throws {
        guard gate.isOpen(ticket) else { throw ActionError.stopped }
        switch action {
        case .move(let point): try move(to: point)
        case .click(let point, let button, let count, let modifiers):
            try holding(modifiers) { try click(point, button, count: count) }
        case .drag(let start, let end): try drag(from: start, to: end)
        case .scroll(let dx, let dy, let point): try scroll(dx, dy, at: point)
        case .press(let chord): try press(chord)
        case .type(let text): try type(text)
        }
    }

    // MARK: Mouse

    private func move(to point: CGPoint) throws {
        try post(mouse(.mouseMoved, .left, at: point, clickNumber: 0))
        pointer = point
    }

    private func click(_ point: CGPoint, _ button: MouseButton, count: Int) throws {
        let (down, up, number): (CGEventType, CGEventType, CGMouseButton) = switch button {
        case .left: (.leftMouseDown, .leftMouseUp, .left)
        case .right: (.rightMouseDown, .rightMouseUp, .right)
        case .middle: (.otherMouseDown, .otherMouseUp, .center)
        }
        try move(to: point)
        for click in 1...max(1, count) {
            // The second click of a double click has to look like one, not like a bounce.
            pause(click == 1 ? 1 : 20)
            try hold(mouse(down, number, clickNumber: click), release: mouse(up, number, clickNumber: click)) {
                pause(4)
            }
        }
    }

    private func drag(from start: CGPoint, to end: CGPoint) throws {
        try move(to: start)
        pause(1)
        try hold(mouse(.leftMouseDown, .left, clickNumber: 1), release: mouse(.leftMouseUp, .left, clickNumber: 1)) {
            // Apps take a drag for a click when it starts, moves or ends too fast.
            pause(10)
            for step in 1...10 {
                let part = CGFloat(step) / 10
                let next = CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part)
                try post(mouse(.leftMouseDragged, .left, at: next, clickNumber: 1))
                // Only now, because a stop lets go at `pointer`, which must be a place the drag has reached.
                pointer = next
                pause(4)
            }
            pause(10)
        }
    }

    private func scroll(_ dx: Int32, _ dy: Int32, at point: CGPoint?) throws {
        if let point {
            try move(to: point)
            pause(1)
        }
        let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                            wheel1: 0 &- dy, wheel2: 0 &- dx, wheel3: 0)
        event?.flags = heldFlags
        if let point { event?.location = point }
        try post(event)
    }

    private func mouse(_ type: CGEventType, _ button: CGMouseButton, at point: CGPoint? = nil,
                       clickNumber: Int) -> CGEvent? {
        let event = CGEvent(mouseEventSource: source, mouseType: type,
                            mouseCursorPosition: point ?? pointer, mouseButton: button)
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(clickNumber))
        event?.flags = heldFlags
        return event
    }

    // MARK: Keys

    private func press(_ chord: KeyChord) throws {
        switch chord.key {
        case .code(let code): try tap(code, holding: chord.modifiers)
        case .character(let character):
            guard let key = layout.key(for: character) else {
                throw ActionError.refused("There is no \"\(character)\" key on this keyboard layout.")
            }
            try tap(key.code, holding: chord.modifiers.union(key.modifiers))
        case .media(let key):
            try hold(Self.media(key, down: true), release: Self.media(key, down: false)) { pause(4) }
        }
    }

    private func type(_ text: String) throws {
        // Any app can turn secure input on, so it only counts when the front app does not say what is focused.
        if focusIsPasswordField() ?? IsSecureEventInputEnabled() {
            throw ActionError.refused("The focused field is a password field, so nothing was typed.")
        }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (index, line) in lines.enumerated() {
            if index > 0 { try tap(CGKeyCode(kVK_Return), holding: []) }
            for piece in typingPieces(of: line) {
                try hold(key(0, down: true, text: piece), release: key(0, down: false, text: piece)) {}
                pause(1)
            }
        }
    }

    private func tap(_ code: CGKeyCode, holding modifiers: Modifiers) throws {
        try holding(modifiers) {
            pause(1)
            try hold(key(code, down: true), release: key(code, down: false)) { pause(4) }
        }
    }

    /// Modifiers are keys of their own. With flags alone macOS goes on believing that they are held.
    private func holding(_ modifiers: Modifiers, _ body: () throws -> Void) throws {
        guard let next = Self.modifierKeys.first(where: { modifiers.contains($0.modifier) }) else { return try body() }
        let before = heldFlags
        heldFlags.insert(next.flag)
        defer { heldFlags = before }
        try hold(key(next.code, down: true), release: key(next.code, down: false, flags: before)) {
            try holding(modifiers.subtracting(next.modifier), body)
        }
    }

    private static let modifierKeys: [(modifier: Modifiers, code: CGKeyCode, flag: CGEventFlags)] = [
        (.control, 59, .maskControl), (.option, 58, .maskAlternate), (.shift, 56, .maskShift),
        (.command, 55, .maskCommand),
    ]

    private func key(_ code: CGKeyCode, down: Bool, flags: CGEventFlags? = nil, text: [UInt16] = []) -> CGEvent? {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return nil }
        // Arrows and function keys carry flags of their own, and system shortcuts look for them.
        let own = code >= 96 ? event.flags.intersection([.maskSecondaryFn, .maskNumericPad]) : []
        event.flags = (flags ?? heldFlags).union(own)
        if !text.isEmpty { event.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
        return event
    }

    static func media(_ key: MediaKey, down: Bool) -> CGEvent? {
        let state = down ? 0xA : 0xB
        return NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                  modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)), timestamp: 0,
                                  windowNumber: 0, context: nil, subtype: 8,
                                  data1: key.rawValue << 16 | state << 8, data2: -1)?.cgEvent
    }

    /// Nil when the front app gives no answer.
    private func focusIsPasswordField() -> Bool? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        // An app that hangs must not hold up the hands.
        AXUIElementSetMessagingTimeout(app, 0.25)
        var focused: CFTypeRef?
        var subrole: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSubroleAttribute as CFString, &subrole)
        return subrole as? String == kAXSecureTextFieldSubrole
    }

    // MARK: Posting

    /// Posts `down`, runs the body, and lets go even after a stop, so that nothing stays held.
    private func hold(_ down: CGEvent?, release: @autoclosure () -> CGEvent?, _ body: () throws -> Void) throws {
        try post(down)
        defer { release().map(send) }
        try body()
    }

    private func post(_ event: CGEvent?) throws {
        guard gate.isOpen(ticket) else { throw ActionError.stopped }
        guard let event else { throw ActionError.refused("macOS did not create the event.") }
        send(event)
    }

    private func send(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: HandsMark.value)
        output(event)
    }

    private func pause(_ milliseconds: UInt32) {
        usleep(milliseconds * 1000)
    }
}

/// Which key writes a character on the person's keyboard.
/// shortcut: ignores layouts that change while Command is held, read that state too when somebody uses one.
private final class KeyboardLayout: NSObject, Sendable {
    typealias Key = (code: CGKeyCode, modifiers: Modifiers)
    /// Plain comes last, so that a key that writes the character by itself replaces the others.
    private static let states: [(modifiers: Modifiers, carbon: Int)] = [
        ([.option, .shift], optionKey | shiftKey), (.option, optionKey), (.shift, shiftKey), ([], 0),
    ]
    private let keys = Mutex<[String: Key]>([:])

    @MainActor override init() {
        super.init()
        read()
        // Without `deliverImmediately` an app that is never in front hears of the change much later.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(read), name: .init(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, suspensionBehavior: .deliverImmediately)
    }

    func key(for character: String) -> Key? {
        keys.withLock { $0[character] }
    }

    /// On the main thread, because macOS ends an app that asks for the layout on any other.
    @MainActor @objc private func read() {
        guard let input = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(input, kTISPropertyUnicodeKeyLayoutData) else { return }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var found: [String: Key] = [:]
        data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            for state in Self.states {
                for code in CGKeyCode(0)...50 {
                    guard let character = Self.character(code, state.carbon, layout) else { continue }
                    found[character] = (code, state.modifiers)
                }
            }
        }
        keys.withLock { $0 = found }
    }

    private static func character(_ code: CGKeyCode, _ modifiers: Int,
                                  _ layout: UnsafePointer<UCKeyboardLayout>) -> String? {
        var deadKeys: UInt32 = 0
        var length = 0
        var units = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), UInt32(modifiers >> 8),
                                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                    &deadKeys, units.count, &length, &units)
        return status == noErr && length > 0 ? String(utf16CodeUnits: units, count: length) : nil
    }
}
