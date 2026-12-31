import CoreGraphics

/// Where a bar stands that belongs to the window of another app: next to the window, so that it covers nothing of it.
/// All frames are in AppKit's points, counted from the bottom left.
public struct BarPlace: Equatable, Sendable {
    /// Seen from the window.
    public enum Side: Sendable { case below, left, right, above, inside }

    public let frame: CGRect
    public let side: Side

    /// `screen` is the part of the screen that the menu bar and the Dock leave free.
    public init(of bar: CGSize, at window: CGRect, on screen: CGRect) {
        let gap: CGFloat = 8, free = screen.insetBy(dx: gap, dy: gap)
        // It ends where the window ends, because the list is on that side. The window can reach beyond the screen.
        let x = min(max(window.maxX - bar.width, free.minX), free.maxX - bar.width)
        // Level with the first lines of the list.
        let y = min(max(window.maxY - 200, free.minY), free.maxY - bar.height)
        let below = window.minY - gap - bar.height, above = window.maxY + gap
        let left = window.minX - gap - bar.width, right = window.maxX + gap

        let corner: CGPoint
        if below >= free.minY {
            (side, corner) = (.below, CGPoint(x: x, y: below))
        } else if window.minX - screen.minX > screen.maxX - window.maxX, left >= free.minX {
            (side, corner) = (.left, CGPoint(x: left, y: y))
        } else if right + bar.width <= free.maxX {
            (side, corner) = (.right, CGPoint(x: right, y: y))
        } else if above + bar.height <= free.maxY {
            (side, corner) = (.above, CGPoint(x: x, y: above))
        } else {
            (side, corner) = (.inside, CGPoint(x: x, y: max(window.minY + gap, free.minY)))
        }
        frame = CGRect(origin: corner, size: bar)
    }
}
