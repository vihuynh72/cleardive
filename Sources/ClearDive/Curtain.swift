import AppKit
import SwiftUI

/// Covers a screen, and has the keyboard meanwhile, so that no key reaches the page below.
@MainActor final class Curtain {
    let panel = CurtainPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private(set) var isUp = false

    init() {
        (panel.backgroundColor, panel.isOpaque, panel.hasShadow) = (.clear, false, false)
        // Above full-screen apps and the menu bar, but below the notch, where the focus can be switched off.
        panel.level = .init(NSWindow.Level.screenSaver.rawValue - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    /// Only the number changes while it is up.
    func show(_ view: CurtainView, on screen: NSScreen?) {
        panel.onBack = view.back
        if isUp, let content = panel.contentView as? CurtainContent { return content.rootView = view }
        guard let screen else { return }
        isUp = true
        let content = CurtainContent(rootView: view)
        content.sizingOptions = []
        panel.contentView = content
        panel.setFrame(screen.frame, display: true)
        panel.makeKeyAndOrderFront(nil)
        AccessibilityNotification.Announcement("\(view.words). \(view.title)").post()
    }

    func close() {
        guard isUp else { return }
        isUp = false
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

final class CurtainPanel: NSPanel {
    var onBack = {}
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }

    /// Return and Escape go back. One that was held down already is still meant for the page.
    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown else { return super.sendEvent(event) }
        if [36, 76, 53].contains(event.keyCode), !event.isARepeat { onBack() }
    }
}

private final class CurtainContent: NSHostingView<CurtainView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct CurtainView: View {
    let title: String, words: String, seconds: Int
    var button = "Back"
    var back = {}
    var stay = {}

    var body: some View {
        VStack(spacing: 0) {
            // A long task becomes smaller, but never less than 40 points.
            Text(title).font(Font(Ink.sans(80, .semibold))).lineLimit(3).minimumScaleFactor(0.5).multilineTextAlignment(.center)
            Text(words).font(Font(Ink.sans(24))).opacity(0.7).padding(.top, 20)
            Button(action: back) {
                HStack(spacing: 16) {
                    Text(button)
                    Text("\(seconds)").font(Font(Ink.mono(28))).opacity(0.6)
                }
                .font(Font(Ink.sans(28, .semibold))).foregroundStyle(Ink.ground)
                .padding(.horizontal, 40).frame(height: 72)
                .background(Ink.ink, in: .rect(cornerRadius: 16)).contentShape(.rect)
            }
            .padding(.top, 64).accessibilityLabel(button)
            Button(action: stay) { Text("I need this").font(Font(Ink.sans(20))).opacity(0.7).padding(16).contentShape(.rect) }.padding(.top, 16)
        }
        .buttonStyle(.plain).foregroundStyle(Ink.ink)
        .frame(maxWidth: 1100).padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.ground.opacity(0.96))
    }
}
