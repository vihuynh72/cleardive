import AppKit
import DiveCore

/// Where a request can be typed, on the black of the open notch. It is a window of its own, because the app in front gets
/// the keyboard back only when the window that had it goes away.
@MainActor
final class TypingField: NSObject, NSTextViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    /// Gets what was typed, or nil when the person has left the field without it.
    var onEnd: (String?) -> Void = { _ in }
    /// Gets how many lines there are now. The notch grows with them.
    var onGrow: (Int) -> Void = { _ in }
    let text = NSTextView()
    /// For a key. While it has the keyboard, macOS lets no other app listen.
    let secret = NSSecureTextField()
    private var isOpen = false, use = NotchState.Typed.request
    private var isSecret: Bool { use == .secret }
    private let scroll = NSScrollView()
    /// A line is this high, and its letters stand that far below its upper edge.
    private static let line: CGFloat = 22, baseline: CGFloat = 17
    private let panel = KeyPanel(contentRect: CGRect(x: 0, y: 0, width: 252, height: line), styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: true)

    override init() {
        super.init()
        let lines = NSMutableParagraphStyle()
        (lines.minimumLineHeight, lines.maximumLineHeight) = (Self.line, Self.line)
        (text.isRichText, text.drawsBackground, text.allowsUndo) = (false, false, true)
        (text.font, text.textColor, text.insertionPointColor) = (Ink.main, NSColor(Ink.ink), NSColor(Ink.ink))
        text.defaultParagraphStyle = lines
        text.typingAttributes = [.font: Ink.main, .foregroundColor: NSColor(Ink.ink), .paragraphStyle: lines]
        text.textContainer?.lineFragmentPadding = 0
        (text.isVerticallyResizable, text.autoresizingMask, text.delegate) = (true, .width, self)
        text.setAccessibilityLabel("What Clear Dive should do")
        (secret.isBezeled, secret.drawsBackground, secret.focusRingType) = (false, false, .none)
        (secret.font, secret.textColor, secret.delegate) = (Ink.main, NSColor(Ink.ink), self)
        secret.cell?.isScrollable = true
        secret.setAccessibilityLabel("The key")
        (scroll.drawsBackground, scroll.hasVerticalScroller) = (false, false)
        (panel.contentView, panel.delegate) = (scroll, self)
        // Only now, because the lines break at the width that it has here.
        (text.frame, scroll.documentView) = (scroll.bounds, text)
        (panel.backgroundColor, panel.isOpaque, panel.hasShadow, panel.level) = (.clear, false, false, .screenSaver)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    /// The first line stands on `start`, in screen coordinates. What was typed before and not sent is still there.
    func open(on start: CGPoint, room: CGFloat, for use: NotchState.Typed = .request) {
        (isOpen, self.use, secret.stringValue) = (true, use, "")
        // A request that was begun is no address.
        if use != .request { text.string = "" }
        panel.contentView = isSecret ? secret : scroll
        // A field of macOS begins its text two points further in.
        panel.setFrame(CGRect(x: start.x - (isSecret ? 2 : 0), y: start.y + Self.baseline - Self.line, width: room, height: Self.line), display: true)
        grow()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(isSecret ? secret : text)
    }

    func close() {
        isOpen = false
        panel.orderOut(nil)
    }

    func send() { end(with: isSecret ? secret.stringValue : text.string) }

    /// Only once, because closing the window also takes the keyboard from it.
    private func end(with request: String?) {
        guard isOpen else { return }
        close()
        if request != nil || use != .request { text.string = "" }
        secret.stringValue = ""
        onGrow(lines)
        onEnd(request)
    }

    /// Up to five lines. After that the text moves up.
    var lines: Int {
        guard !isSecret else { return secret.stringValue.isEmpty ? 0 : 1 }
        guard !text.string.isEmpty, let layout = text.layoutManager, let box = text.textContainer else { return 0 }
        layout.ensureLayout(for: box)
        return min(Int((layout.usedRect(for: box).height / Self.line).rounded()), 5)
    }

    /// Downwards, because the first line stays where it is.
    private func grow() {
        let lines = lines, frame = panel.frame, height = CGFloat(max(lines, 1)) * Self.line
        panel.setFrame(CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), display: true)
        onGrow(lines)
    }

    func textDidChange(_ notification: Notification) { grow() }
    func controlTextDidChange(_ notification: Notification) { grow() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy action: Selector) -> Bool { self.textView(textView, doCommandBy: action) }

    func textView(_ textView: NSTextView, doCommandBy action: Selector) -> Bool {
        switch action {
        case #selector(NSResponder.insertNewline): send()
        case #selector(NSResponder.cancelOperation): end(with: nil)
        default: return false
        }
        return true
    }

    /// Whoever goes to copy a key comes back with it, and clicks on the field again.
    func windowDidResignKey(_ notification: Notification) { if use == .request { end(with: nil) } }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    /// An app without a menu bar has no Edit menu, and without one these keys do nothing.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let edits = ["v": #selector(NSText.paste), "c": #selector(NSText.copy(_:)), "x": #selector(NSText.cut),
                     "a": #selector(NSText.selectAll), "z": Selector(("undo:"))]
        guard event.modifierFlags.contains(.command), let edit = event.charactersIgnoringModifiers.flatMap({ edits[$0] }) else {
            return super.performKeyEquivalent(with: event)
        }
        return NSApp.sendAction(edit, to: nil, from: self)
    }
}
