import CoreGraphics
import Foundation

/// What a model gets to see of the Mac at one moment.
public struct Scene: Equatable, Sendable {
    public struct Picture: Equatable, Sendable {
        public let jpeg: Data
        /// In pixels.
        public let size: CGSize
        /// The part of the screen it shows, in global points with the origin at the top left.
        public let area: CGRect

        public init(jpeg: Data, size: CGSize, area: CGRect) {
            (self.jpeg, self.size, self.area) = (jpeg, size, area)
        }
    }

    /// The app in front, such as "Safari", and the title of its window.
    public let app, title: String
    /// What can be clicked in that window. Models name them by number, counted from 1.
    public let controls: [Control]
    /// Nil when the model may not see the screen.
    public let picture: Picture?
    /// The text that is selected.
    public let selection: String
    /// Whether all controls of the window are in the list. A large page can take too long.
    public let isWhole: Bool

    public init(app: String, title: String, controls: [Control], picture: Picture?, selection: String = "", isWhole: Bool = true) {
        (self.app, self.title, self.controls, self.picture, self.selection, self.isWhole) = (app, title, controls, picture, selection, isWhole)
    }

    /// Where a target is, in global points. Nil when there is no such control, or the place is not in the picture.
    public func point(of target: Step.Target) -> CGPoint? {
        switch target {
        case .control(let number):
            guard controls.indices.contains(number - 1) else { return nil }
            let frame = controls[number - 1].frame
            return CGPoint(x: frame.midX, y: frame.midY)
        case .place(let x, let y):
            guard let picture, CGRect(origin: .zero, size: picture.size).contains(CGPoint(x: x, y: y)) else { return nil }
            return CGPoint(x: picture.area.minX + Double(x) / picture.size.width * picture.area.width,
                           y: picture.area.minY + Double(y) / picture.size.height * picture.area.height)
        }
    }
}
