// Adapted from FlashCUA, live/mac/Sources/Live/Hands.swift (Apache-2.0, Copyright 2026 FlashCUA contributors).
// Changed: rewritten around tickets that are checked before every event, with typed actions, a second
// scroll axis, media keys and a password field check. The pointer goes back at once, as one more event, and
// what the person moved meanwhile is counted. Overlay and held keys left out.
import AppKit
import Carbon.HIToolbox
import DiveCore
import Synchronization

/// Moves the mouse and presses keys, one action after the other on its own queue.
final class Hands: @unchecked Sendable {
    private let gate: Gate
    private let output: (CGEvent) -> Void
    private let pointerPlace: () -> CGPoint?
    private let travelled: () -> CGVector
    private let isHeld: () -> Bool
    private let isAtAPassword: () -> Bool
    private let board: NSPasteboard
    private let layout: KeyboardLayout
    private let queue = DispatchQueue(label: "app.cleardive.hands", qos: .userInteractive)
    private let source = CGEventSource(stateID: .hidSystemState)

    // Only touched on the queue.
    private var ticket: Gate.Ticket
    private var pointer = CGPoint.zero
    private var heldFlags: CGEventFlags = []
    private var lastPress = ContinuousClock.now
    /// Holds a text that no app has taken yet.
    @MainActor private var clipboard: Clipboard?
    /// Where the person had the pointer when it was given back, and how far they had moved it in all by then.
    private var home: (place: CGPoint, travelled: CGVector, time: ContinuousClock.Instant)?

    /// `travelled` is how far the person has moved the pointer since the app started. Tests pass functions of their own,
    /// so that no event reaches the Mac.
    @MainActor init(gate: Gate, output: @escaping (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) },
                    pointerPlace: @escaping () -> CGPoint? = { CGEvent(source: nil)?.location },
                    travelled: @escaping () -> CGVector = { .zero },
                    isHeld: @escaping () -> Bool = Hands.personHoldsAButton, isAtAPassword: @escaping () -> Bool = Hands.isAtAPassword,
                    board: NSPasteboard = .general) {
        self.gate = gate
        self.output = output
        self.pointerPlace = pointerPlace
        self.travelled = travelled
        self.isHeld = isHeld
        self.isAtAPassword = isAtAPassword
        self.board = board
        ticket = gate.ticket()
        layout = KeyboardLayout()
        // Otherwise macOS ignores the person's own mouse and keyboard for a moment after each event.
        source?.localEventsSuppressionInterval = 0
    }

    /// Returns when the action is done. Throws `ActionError.stopped` once the ticket is worthless.
    /// With `givingPointerBack` the pointer is then where the person has it, after a stop too. While they hold a mouse
    /// button nothing is done, because letting go of ours would let go of what they drag.
    func perform(_ action: Action, ticket: Gate.Ticket, givingPointerBack: Bool = false) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                self.ticket = ticket
                guard givingPointerBack else { return done.resume(with: Result { try self.run(action) }) }
                guard !self.staysHeld() else { return done.resume(throwing: ActionError.stopped) }
                let before = self.travelled(), theirs = self.personsPlace(before) ?? self.pointer
                self.pointer = theirs
                let result = Result { try self.run(action) }
                // Keys, and actions that never began, leave it alone.
                if self.pointer != theirs { self.giveBack(theirs, before, after: action) }
                done.resume(with: result)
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
        case .paste(let text): try paste(text)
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

    /// macOS needs a few milliseconds to see that our own click is over. A button that the person holds stays down.
    private func staysHeld() -> Bool {
        for _ in 0..<25 {
            guard isHeld() else { return false }
            pause(2)
        }
        return true
    }

    static func personHoldsAButton() -> Bool {
        [.left, .right, .center].contains { CGEventSource.buttonState(.hidSystemState, button: $0) }
    }

    /// For a moment after the pointer was given back, macOS may still say that it is at the place of the last action.
    private func personsPlace(_ now: CGVector) -> CGPoint? {
        guard let home, home.time.duration(to: .now) < .milliseconds(100) else { return pointerPlace() }
        return home.place.moved(from: home.travelled, to: now)
    }

    /// Sends the pointer back with one more event, which cannot overtake the click as a pointer set directly could.
    private func giveBack(_ theirs: CGPoint, _ before: CGVector, after action: Action) {
        // Some programs ask where the pointer is when a click reaches them, and open their menu there.
        if case .click(_, .right, _, _) = action { pause(60) } else { pause(5) }
        let now = travelled()
        pointer = theirs.moved(from: before, to: now)
        mouse(.mouseMoved, .left, clickNumber: 0).map(send)
        home = (pointer, now, .now)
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
        defer { lastPress = .now }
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

    private func paste(_ text: Answer.Text) throws {
        try keepOutOfPasswords()
        let clipboard = onMain {
            self.returnClipboard()
            self.clipboard = Clipboard(text, on: self.board)
            return self.clipboard
        }
        guard let clipboard else { return try type(text.words) }
        try press(KeyChord("cmd+v"))
        guard clipboard.isTaken() else {
            throw ActionError.refused("Nothing took the text with cmd+v. It lies on the clipboard now, so click where it belongs and use the app's own Paste.")
        }
        onMain { self.returnClipboard() }
    }

    /// The person gets back what they had copied, at the end of the work at the latest.
    func giveClipboardBack() { queue.async { self.onMain { self.returnClipboard() } } }

    @MainActor private func returnClipboard() {
        clipboard?.putBack()
        clipboard = nil
    }

    /// Goes over to the main thread and waits, so that a paste stays one action. The main thread never waits for this queue.
    private func onMain<T: Sendable>(_ act: @MainActor () -> T) -> T { DispatchQueue.main.sync { MainActor.assumeIsolated(act) } }

    private func keepOutOfPasswords() throws {
        if isAtAPassword() { throw ActionError.refused("The focused field is a password field, so nothing was typed.") }
    }

    private func type(_ text: String) throws {
        try keepOutOfPasswords()
        // Browsers take text on a faster way than keys, so it would overtake a "select all" right before it.
        let sincePress = Int(lastPress.duration(to: .now) / .milliseconds(1))
        if sincePress < 40 { pause(UInt32(40 - sincePress)) }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        // Whether Tab leads from field to field. In a table the keyboard stays where it is.
        var isForm = true
        for (index, line) in lines.enumerated() {
            if index > 0 { try tap(CGKeyCode(kVK_Return), holding: []) }
            // Between two cells of a table it has to be the key, and not the sign.
            for (index, cell) in line.split(separator: "\t", omittingEmptySubsequences: false).enumerated() {
                if index > 0 {
                    let before = isForm ? Self.focus() : nil
                    try tap(CGKeyCode(kVK_Tab), holding: [])
                    if isForm { isForm = hasLeft(before) }
                    // The next field can be one for a password.
                    try keepOutOfPasswords()
                }
                for piece in typingPieces(of: cell) {
                    try hold(key(0, down: true, text: piece), release: key(0, down: false, text: piece)) {}
                    pause(1)
                }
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

    /// The app gets to the key when it has time.
    private func hasLeft(_ field: AXUIElement?) -> Bool {
        for _ in 0..<30 {
            pause(4)
            if let field, let now = Self.focus(), !CFEqual(now, field) { return true }
        }
        return false
    }

    /// Any app can turn secure input on, so it only counts when the front app does not say what is focused.
    static func isAtAPassword() -> Bool {
        guard let focus = focus() else { return IsSecureEventInputEnabled() }
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(focus, kAXSubroleAttribute as CFString, &subrole)
        return subrole as? String == kAXSecureTextFieldSubrole
    }

    /// What has the keyboard. Nil when the front app gives no answer.
    private static func focus() -> AXUIElement? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        // An app that hangs must not hold up the hands.
        AXUIElementSetMessagingTimeout(app, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        return (focused as! AXUIElement)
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

private extension CGPoint {
    func moved(from: CGVector, to: CGVector) -> CGPoint { CGPoint(x: x + to.dx - from.dx, y: y + to.dy - from.dy) }
}
