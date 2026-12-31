import CoreGraphics

/// The numbers for "show numbers": which things on the screen get one, and where it stands.
public struct Tags: Equatable, Sendable {
    public struct Tag: Equatable, Sendable {
        /// Which control it belongs to, counted from 1, and where the number stands. In global points, with the origin at the top left.
        public let control: Int, frame: CGRect
        /// Whether a click on it may send, pay or delete something.
        public let isFinal: Bool
    }

    /// The first one is number 1.
    public let all: [Tag]

    public static let height: CGFloat = 15
    /// More would cover the window, and nobody finds theirs among them.
    public static let most = 250

    /// As people read: line by line, and from left to right. `chosen` are those that get one, by their place in the list, and
    /// otherwise all do. `area` is the part of the screen that is seen, and `width` how wide a number is.
    public init(_ controls: [Control], chosen: Set<Int>? = nil, in area: CGRect, width: (Int) -> CGFloat) {
        var things: [(control: Int, frame: CGRect)] = [], final: [CGRect] = []
        for (i, control) in controls.enumerated() {
            let frame = control.frame.intersection(area)
            guard !frame.isNull, min(frame.width, frame.height) >= 6 else { continue }
            if ByName.mayBeFinal(control) { final.append(frame) }
            // A button often lies in a link, and it does not matter which of them is clicked.
            if let same = things.firstIndex(where: { abs($0.frame.midX - frame.midX) < 8 && abs($0.frame.midY - frame.midY) < 8 }) {
                if frame.width < things[same].frame.width { things[same] = (i + 1, frame) }
            } else {
                things.append((i + 1, frame))
            }
        }
        // What differs by a few points stands in one line all the same.
        var lines: [(y: CGFloat, things: [(control: Int, frame: CGRect)])] = []
        for thing in things.sorted(by: { $0.frame.midY < $1.frame.midY }) {
            let y = thing.frame.midY
            if let last = lines.last, y - last.y < 8 { lines[lines.count - 1].things.append(thing) } else { lines.append((y, [thing])) }
        }
        let shown = lines.flatMap { $0.things.sorted { $0.frame.minX < $1.frame.minX } }
        // Nearly everything has an empty edge.
        let covered = shown.prefix(2 * Self.most).map { $0.frame.insetBy(dx: 3, dy: 3) }
        var tags: [Tag] = []
        for (control, frame) in shown.filter({ chosen?.contains($0.control - 1) ?? true }).prefix(Self.most) {
            let size = CGSize(width: width(tags.count + 1), height: Self.height)
            // The number of a word stands in front of it, and that of an icon above it. Behind it, it would seem to belong to the
            // next word, and below it to the next line, so that is only for where there is hardly any other room.
            let isIcon = frame.width < 40, x = isIcon ? frame.midX - size.width / 2 : frame.minX
            let before = CGPoint(x: frame.minX - size.width - 1, y: frame.midY - size.height / 2), above = CGPoint(x: x, y: frame.minY - size.height + 3)
            let places = [isIcon ? above : before, isIcon ? before : above, CGPoint(x: x, y: frame.maxY - 3)].map {
                CGRect(origin: CGPoint(x: min(max($0.x, area.minX), area.maxX - size.width), y: min(max($0.y, area.minY), area.maxY - size.height)), size: size)
            }
            /// How much of the window nobody could see any more, and a number least of all.
            func cost(_ place: CGRect) -> CGFloat {
                func hidden(_ frame: CGRect) -> CGFloat { let part = place.intersection(frame); return part.isNull ? 0 : part.width * part.height }
                return covered.reduce(0) { $0 + hidden($1) } + tags.reduce(0) { $0 + 100 * hidden($1.frame) } + (place == places[2] ? 100 : 0)
            }
            let best = places.min { cost($0) < cost($1) }!
            tags.append(Tag(control: control, frame: best, isFinal: final.contains { $0.contains(CGPoint(x: frame.midX, y: frame.midY)) }))
        }
        all = tags
    }
}
