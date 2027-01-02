import CoreGraphics
import Foundation
import ImageIO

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

    /// Whether somebody would say that nothing is different, whatever a clock or a caret does.
    func looksLike(_ other: Scene) -> Bool {
        (app, title) == (other.app, other.title) && controls == other.controls
            && (picture?.jpeg == other.picture?.jpeg || zip(picture?.dots ?? [], other.picture?.dots ?? []).allSatisfy { abs(Int($0) - Int($1)) < 12 })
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

private extension Scene.Picture {
    /// The picture in 32 by 32 shades of grey.
    var dots: [UInt8] {
        var dots = [UInt8](repeating: 0, count: 1024)
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return dots }
        let context = CGContext(data: &dots, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        context?.interpolationQuality = .medium
        context?.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        return dots
    }
}
