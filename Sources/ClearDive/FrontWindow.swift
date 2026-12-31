import AppKit

/// The frame of an app's window that is nearest to the person, in global points from the top left, as events are.
@MainActor func frontWindow(of app: pid_t?) -> CGRect? { windows(of: app).first }

/// The frames of all its windows on the screen, sheets included, from front to back.
@MainActor func windows(of app: pid_t?) -> [CGRect] {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    return windows.filter { $0[kCGWindowOwnerPID as String] as? pid_t == app && $0[kCGWindowLayer as String] as? Int == 0 }
        .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
}

/// Whether macOS has a question on the screen, about a permission or for a password. Only the person may answer those.
func macOSAsks() -> Bool {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.contains { ["UserNotificationCenter", "SecurityAgent"].contains($0[kCGWindowOwnerName as String] as? String) }
}
