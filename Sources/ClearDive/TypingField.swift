import AppKit

/// Where a request can be typed, on the black of the open notch. It is a window of its own, because the app in front gets
/// the keyboard back only when the window that had it goes away.
@MainActor
final class TypingField: NSObject, NSTextViewDelegate, NSWindowDelegate {
    /// The edge is what stays free below the text, so that its lines stand as far apart as those above it.
    static let rows = 3, edge: CGFloat = 13
    /// Gets what was typed, or nil when the person has left the field without it.
    var onEnd: (String?) -> Void = { _ in }
    let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 240, height: 66))
    private var isOpen = false
    private let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)

    override init() {
        super.init()
        let lines = NSMutableParagraphStyle()
        (lines.minimumLineHeight, lines.maximumLineHeight) = (22, 22)
        (text.isRichText, text.drawsBackground, text.allowsUndo) = (false, false, true)
        (text.font, text.textColor, text.insertionPointColor) = (NotchFace.font, NSColor(Ink.ink), NSColor(Ink.lime))
        text.defaultParagraphStyle = lines
        text.typingAttributes = [.font: NotchFace.font, .foregroundColor: NSColor(Ink.ink), .paragraphStyle: lines]
        text.textContainer?.lineFragmentPadding = 0
        (text.isVerticallyResizable, text.autoresizingMask, text.delegate) = (true, .width, self)
        text.setAccessibilityLabel("What Clear Dive should do")
        let scroll = NSScrollView()
        (scroll.documentView, scroll.drawsBackground, scroll.hasVerticalScroller) = (text, false, false)
        (panel.contentView, panel.delegate) = (scroll, self)
        (panel.backgroundColor, panel.isOpaque, panel.hasShadow, panel.level) = (.clear, false, false, .screenSaver)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    /// In screen coordinates. What was typed before and not sent is still there.
    func open(in frame: CGRect) {
        isOpen = true
        panel.setFrame(frame, display: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(text)
    }

    func close() {
        isOpen = false
        panel.orderOut(nil)
    }

    /// Only once, because closing the window also takes the keyboard from it.
    private func end(with request: String?) {
        guard isOpen else { return }
        close()
        if request != nil { text.string = "" }
        onEnd(request)
    }

    func textView(_ textView: NSTextView, doCommandBy action: Selector) -> Bool {
        switch action {
        case #selector(NSResponder.insertNewline): end(with: text.string)
        case #selector(NSResponder.cancelOperation): end(with: nil)
        default: return false
        }
        return true
    }

    func windowDidResignKey(_ notification: Notification) { end(with: nil) }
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
