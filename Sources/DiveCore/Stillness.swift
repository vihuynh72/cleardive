import CoreGraphics
import Foundation

/// Decides when the screen has come to rest, from what changed and when. Places are global points, times are seconds.
public struct Stillness: Sendable {
    /// Nothing may change for this long.
    public static let pause = 0.12
    /// A text cursor and a small spinner fit into a square of this size. They never rest, so they do not count.
    /// But a page that fills up in small pieces does, and there each piece is in a new place.
    static let small: CGFloat = 64
    /// How long a place counts as the same one that never rests, and how long a change is remembered at all.
    static let recent = 1.5, memory = 10.0

    private var changes: [(area: CGRect, time: TimeInterval, isNew: Bool)] = []

    public init() {}

    /// `drawn` was drawn again, and `changed` is the part of it that looks different now.
    public mutating func add(drawn: CGRect, changed: CGRect, at time: TimeInterval) {
        changes.removeAll { time - $0.time > Self.memory }
        // Something this flat is a loading bar. It grows by a few points at a time, but is drawn again in its whole length.
        let area = drawn.height <= 6 ? drawn : changed
        let isKnown = changes.contains { change in
            guard time - change.time <= Self.recent else { return false }
            let both = change.area.intersection(area)
            return both.width * both.height > area.width * area.height / 2
        }
        changes.append((area, time, !isKnown))
    }

    /// When the region will have rested for long enough, if nothing else changes in it. Without a region it is the whole
    /// screen. The pause begins at `start` at the earliest, because apps need a moment to react to what was just done.
    public func rest(in region: CGRect?, since start: TimeInterval) -> TimeInterval {
        let inside = Self.inside(region)
        let last = changes.last { $0.area.size(in: inside) > ($0.isNew ? 0 : Self.small) }
        return max(start, last?.time ?? start) + Self.pause
    }

    /// Whether something larger than a text cursor has changed inside the region after a time.
    public func hasChanged(in region: CGRect?, since start: TimeInterval) -> Bool {
        let inside = Self.inside(region)
        return changes.contains { $0.time > start && $0.area.size(in: inside) > Self.small }
    }

    /// The same for a word, which is smaller than that but has come with what lies around it, such as a menu.
    public func hasChanged(around word: CGRect, since start: TimeInterval) -> Bool {
        hasChanged(in: word.insetBy(dx: min(0, word.width / 2 - 40), dy: min(0, word.height / 2 - 10)), since: start)
    }

    /// What lies behind a window shows a little at its round corners and in the pixels along its edges.
    private static func inside(_ region: CGRect?) -> CGRect { region?.insetBy(dx: 5, dy: 5) ?? .infinite }
}

private extension CGRect {
    /// The longer side of the part that is inside.
    func size(in region: CGRect) -> CGFloat {
        let part = intersection(region)
        return part.isNull ? 0 : max(part.width, part.height)
    }
}
