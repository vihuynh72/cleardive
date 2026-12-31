import CoreGraphics

/// What the notch is showing.
public enum NotchState: Equatable, CaseIterable, Sendable {
    /// Nothing but the notch itself.
    case asleep
    /// The pointer is on the notch, so it says what it is.
    case peek
    /// The card that asks for the missing permissions.
    case setup
}

/// How big the black shape is in each state, and where its panel sits, in points.
public struct NotchLayout: Equatable, Sendable {
    public let closed: CGSize
    public let hasNotch: Bool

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

    public func size(for state: NotchState) -> CGSize {
        switch state {
        case .asleep: closed
        case .peek: CGSize(width: max(closed.width, 280), height: closed.height + 34)
        case .setup: CGSize(width: max(closed.width, 460), height: closed.height + 252)
        }
    }

    /// The panel keeps this frame in every state, so the shape can grow without moving a window.
    public func panelFrame(on screen: CGRect) -> CGRect {
        let size = CGSize(width: 480, height: 340)
        return CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height,
                      width: size.width, height: size.height)
    }
}
