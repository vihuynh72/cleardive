import AppKit

/// The frame of an app's window that is nearest to the person, in global points from the top left, as events are.
@MainActor func frontWindow(of app: pid_t?) -> CGRect? {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    let window = windows.first {
        $0[kCGWindowOwnerPID as String] as? pid_t == app && $0[kCGWindowLayer as String] as? Int == 0
    }
    guard let bounds = window?[kCGWindowBounds as String] as? NSDictionary else { return nil }
    return CGRect(dictionaryRepresentation: bounds)
}
