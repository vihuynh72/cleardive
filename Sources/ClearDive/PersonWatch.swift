import AppKit
import Carbon.HIToolbox
import DiveCore
import Synchronization

/// Listens to the person's own mouse and keyboard, and never to events from the hands.
/// The app keeps one for as long as it runs.
final class PersonWatch: @unchecked Sendable {
    private let onSign: @Sendable (PersonSigns.Sign) -> Void
    private var tap: CFMachPort?
    private var signs = PersonSigns()
    private var escapeKey: EventHotKeyRef?
    private let isWorking = Atomic(false)
    private static let escapeID = EventHotKeyID(signature: OSType(HandsMark.value), id: 1)

    /// `onSign` runs on the watch's own thread or the main thread, and must return at once.
    @MainActor init(onSign: @escaping @Sendable (PersonSigns.Sign) -> Void) {
        self.onSign = onSign
        listenForEscapeKey()
    }

    /// Returns false when the app may not listen yet. Call it again once the permission is given.
    @MainActor func start() -> Bool {
        guard tap == nil else { return true }
        // Creating a tap without the permission would make macOS show its own prompt.
        guard CGPreflightListenEventAccess() else { return false }
        let types: [CGEventType] = [
            .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel,
        ]
        tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: types.reduce(0) { $0 | 1 << $1.rawValue },
            callback: { _, type, event, watch in
                Unmanaged<PersonWatch>.fromOpaque(watch!).takeUnretainedValue().handle(type, event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard tap != nil else { return false }
        // On a thread of its own, so that a busy main thread cannot hold up a stop.
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, self.tap, 0), .commonModes)
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard event.getIntegerValueField(.eventSourceUserData) != HandsMark.value else { return }
        guard let sign = sign(of: type, event) else { return }
        // Between requests the person simply uses the Mac, which must not spoil the next one.
        if sign == .stop || isWorking.load(ordering: .relaxed) { onSign(sign) }
    }

    private func sign(of type: CGEventType, _ event: CGEvent) -> PersonSigns.Sign? {
        let now = ProcessInfo.processInfo.systemUptime
        switch type {
        case .keyDown:
            return signs.key(UInt16(event.getIntegerValueField(.keyboardEventKeycode)),
                             isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0, at: now)
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return signs.moved(by: hypot(event.getDoubleValueField(.mouseEventDeltaX),
                                         event.getDoubleValueField(.mouseEventDeltaY)), at: now)
        case .scrollWheel:
            // A page can still be gliding after the person has let go.
            return event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0 ? .person : nil
        default:
            return .person
        }
    }

    // MARK: While the hands work

    /// While true, any input of the person counts, and one plain Escape means stop, even in a password
    /// field, which hides keys from the tap. It takes Escape away from every app, so it ends with the work.
    @MainActor var working = false {
        didSet {
            isWorking.store(working, ordering: .relaxed)
            updateEscapeKey()
        }
    }

    /// Set while the hands press Escape themselves, which the hot key would swallow and read as a stop.
    @MainActor var handsPressEscape = false {
        didSet { updateEscapeKey() }
    }

    @MainActor private func updateEscapeKey() {
        let wanted = working && !handsPressEscape
        if wanted, escapeKey == nil {
            RegisterEventHotKey(UInt32(kVK_Escape), 0, Self.escapeID, GetApplicationEventTarget(), 0, &escapeKey)
        } else if !wanted, let key = escapeKey {
            UnregisterEventHotKey(key)
            escapeKey = nil
        }
    }

    @MainActor private func listenForEscapeKey() {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, watch in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            // Other hot keys of this app come through here too.
            guard id.signature == PersonWatch.escapeID.signature, id.id == PersonWatch.escapeID.id else {
                return OSStatus(eventNotHandledErr)
            }
            Unmanaged<PersonWatch>.fromOpaque(watch!).takeUnretainedValue().onSign(.stop)
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
    }
}
