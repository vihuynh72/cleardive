import AppKit

/// Where a request can be typed, on the black of the open notch. It is a window of its own, because the app in front gets
/// the keyboard back only when the window that had it goes away.
@MainActor
final class TypingField: NSObject, NSTextViewDelegate, NSWindowDelegate {
    /// Gets what was typed, or nil when the person has left the field without it.
    var onEnd: (String?) -> Void = { _ in }
    /// Gets how many lines there are now. The notch grows with them.
    var onGrow: (Int) -> Void = { _ in }
    let text = NSTextView()
    private var isOpen = false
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
        let scroll = NSScrollView()
        (scroll.drawsBackground, scroll.hasVerticalScroller) = (false, false)
        (panel.contentView, panel.delegate) = (scroll, self)
        // Only now, because the lines break at the width that it has here.
        (text.frame, scroll.documentView) = (scroll.bounds, text)
        (panel.backgroundColor, panel.isOpaque, panel.hasShadow, panel.level) = (.clear, false, false, .screenSaver)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    /// The first line stands on `start`, in screen coordinates. What was typed before and not sent is still there.
    func open(on start: CGPoint, room: CGFloat) {
        isOpen = true
        panel.setFrame(CGRect(x: start.x, y: start.y + Self.baseline - Self.line, width: room, height: Self.line), display: true)
        grow()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(text)
    }

    func close() {
        isOpen = false
        panel.orderOut(nil)
    }

    func send() { end(with: text.string) }

    /// Only once, because closing the window also takes the keyboard from it.
    private func end(with request: String?) {
        guard isOpen else { return }
        close()
        onEnd(request)
        guard request != nil else { return }
        text.string = ""
        onGrow(0)
    }

    /// Up to five lines. After that the text moves up.
    var lines: Int {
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

    func textView(_ textView: NSTextView, doCommandBy action: Selector) -> Bool {
        switch action {
        case #selector(NSResponder.insertNewline): send()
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
