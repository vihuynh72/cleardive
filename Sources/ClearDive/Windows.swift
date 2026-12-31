import AppKit
import ApplicationServices
import DiveCore

/// Moves the window in front.
@MainActor
enum Windows {
    static func put(_ place: Command.Place) async throws {
        guard let app = NSWorkspace.shared.frontmostApplication else { throw none }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.5)
        guard let window = window(of: element), let now = frame(of: window) else { throw none }
        if copy(window, "AXFullScreen") as? Bool == true {
            AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, kCFBooleanFalse)
            // It takes its time to come back, and nothing can be moved meanwhile.
            try await Task.sleep(for: .seconds(1.2))
        }
        // On the screen that has most of it. AppKit counts from the bottom, and Accessibility from the top.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let areas = NSScreen.screens.map { CGRect(x: $0.visibleFrame.minX, y: top - $0.visibleFrame.maxY, width: $0.visibleFrame.width, height: $0.visibleFrame.height) }
        func shared(_ area: CGRect) -> CGFloat { let part = area.intersection(now); return part.isNull ? 0 : part.width * part.height }
        guard let area = areas.max(by: { shared($0) < shared($1) }) else { throw none }
        let goal = place.frame(in: area, size: now.size)
        // While this is on, browsers move their windows slowly and stop half way.
        let isEnhanced = copy(element, "AXEnhancedUserInterface") as? Bool == true
        if isEnhanced { AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        defer { if isEnhanced { AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) } }
        // Once more at the end, because a window cannot become larger than its place allows.
        set(goal.size, of: window)
        guard set(goal.origin, of: window) else { throw ActionError.refused("This window does not let itself be moved.") }
        set(goal.size, of: window)
    }

    private static let none = ActionError.refused("There is no window in front.")

    private static func window(of app: AXUIElement) -> AXUIElement? {
        [kAXFocusedWindowAttribute, kAXMainWindowAttribute].lazy.compactMap { copy(app, $0) }
            .first { CFGetTypeID($0) == AXUIElementGetTypeID() }.map { $0 as! AXUIElement }
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var place = CGPoint.zero, size = CGSize.zero
        guard let a = copy(window, kAXPositionAttribute), let b = copy(window, kAXSizeAttribute), CFGetTypeID(a) == AXValueGetTypeID(),
              CFGetTypeID(b) == AXValueGetTypeID(), AXValueGetValue(a as! AXValue, .cgPoint, &place), AXValueGetValue(b as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: place, size: size)
    }

    @discardableResult private static func set(_ size: CGSize, of window: AXUIElement) -> Bool {
        var size = size
        return AXValueCreate(.cgSize, &size).map { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, $0) == .success } ?? false
    }

    private static func set(_ place: CGPoint, of window: AXUIElement) -> Bool {
        var place = place
        return AXValueCreate(.cgPoint, &place).map { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, $0) == .success } ?? false
    }

    private static func copy(_ element: AXUIElement, _ key: String) -> AnyObject? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }
}
