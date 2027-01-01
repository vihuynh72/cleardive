import AppKit

/// A window on the screen, or a sheet. Its frame is in global points from the top left, as events are.
struct ScreenWindow { let number: Int, app: pid_t, frame: CGRect }

/// All of them, from front to back.
@MainActor func windows() -> [ScreenWindow] {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    return windows.filter { $0[kCGWindowLayer as String] as? Int == 0 }.compactMap { window in
        guard let number = window[kCGWindowNumber as String] as? Int, let app = window[kCGWindowOwnerPID as String] as? pid_t, let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        return ScreenWindow(number: number, app: app, frame: frame)
    }
}

/// The frame of an app's window that is nearest to the person.
@MainActor func frontWindow(of app: pid_t?) -> CGRect? { windows().first { $0.app == app }?.frame }

/// The display that holds most of a window.
func display(of window: CGRect) -> CGDirectDisplayID {
    var displays = [CGDirectDisplayID](repeating: 0, count: 8), count: UInt32 = 0
    CGGetDisplaysWithRect(window, 8, &displays, &count)
    func held(by display: CGDirectDisplayID) -> CGFloat {
        let part = CGDisplayBounds(display).intersection(window)
        return part.width * part.height
    }
    return displays.prefix(Int(count)).max { held(by: $0) < held(by: $1) } ?? CGMainDisplayID()
}

/// Whether macOS has a question on the screen, about a permission or for a password. Only the person may answer those.
func macOSAsks() -> Bool {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.contains { ["UserNotificationCenter", "SecurityAgent"].contains($0[kCGWindowOwnerName as String] as? String) }
}
