import CoreGraphics

/// Where the notch is, and where its panel sits, in points.
public struct NotchLayout: Equatable, Sendable {
    /// The notch itself, or a place as large where a screen has none.
    public let closed: CGSize
    public let hasNotch: Bool

    /// What is black while the app sleeps. Without a notch that is nothing.
    public var asleep: CGSize { CGSize(width: closed.width, height: hasNotch ? closed.height : 0) }

    /// `left` and `right` are the free strips beside the notch, nil on a screen without one.
    public init(screenWidth: CGFloat, left: CGFloat?, right: CGFloat?, inset: CGFloat, menuBar: CGFloat) {
        if let left, let right, inset > 0 {
            // The cutout is one point taller than the inset macOS reports.
            closed = CGSize(width: screenWidth - left - right, height: inset + 1)
            hasNotch = true
        } else {
            closed = CGSize(width: 185, height: max(menuBar, 24))
            hasNotch = false
        }
    }

    /// The panel keeps this frame in every state, so the shape can grow without moving a window.
    public func panelFrame(on screen: CGRect) -> CGRect {
        let size = CGSize(width: 480, height: 680)
        return CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height,
                      width: size.width, height: size.height)
    }
}
