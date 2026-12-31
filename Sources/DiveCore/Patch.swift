import CoreGraphics

/// A picture as it lies in memory, one number for each pixel.
public struct Pixels {
    let start: UnsafePointer<UInt32>
    let width, height: Int
    /// How many numbers there are from one line to the next.
    let row: Int

    public init(_ start: UnsafePointer<UInt32>, width: Int, height: Int, row: Int) {
        (self.start, self.width, self.height, self.row) = (start, width, height, row)
    }
}

/// A small piece of the screen, to find the places that look the same.
public struct Patch: Sendable {
    /// How far it reaches to each side, in pixels. Enough for a few letters of a button.
    private static let reach = 8
    private static let side = 2 * reach + 1
    private let pixels: [UInt32]

    /// Nil too close to the edge.
    public init?(around x: Int, _ y: Int, in picture: Pixels) {
        let reach = Self.reach
        guard x >= reach, y >= reach, x < picture.width - reach, y < picture.height - reach else { return nil }
        pixels = (y - reach...y + reach).flatMap { line in (x - reach...x + reach).map { picture.start[line * picture.row + $0] } }
    }

    /// The middle of each place inside the area that looks the same, from the top. Empty when it is everywhere, as the
    /// ground of a page is, because then it stands for nothing.
    public func places(in picture: Pixels, area: CGRect) -> [CGPoint] {
        let reach = Self.reach
        let area = area.intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height)).insetBy(dx: Double(reach), dy: Double(reach))
        guard !area.isEmpty else { return [] }
        var found: [CGRect] = [], count = 0
        for y in Int(area.minY)..<Int(area.maxY) {
            var x = Int(area.minX)
            while x < Int(area.maxX) {
                defer { x += 1 }
                guard isSame(as: picture, at: x, y) else { continue }
                count += 1
                guard count < Int(area.width * area.height / 20) else { return [] }
                // A plain area matches at every place inside it, and those belong together.
                let here = CGRect(x: x, y: y, width: 1, height: 1), near = here.insetBy(dx: -2, dy: -2)
                if let index = found.lastIndex(where: near.intersects) { found[index] = found[index].union(here) } else { found.append(here) }
            }
        }
        return found.map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    private func isSame(as picture: Pixels, at x: Int, _ y: Int) -> Bool {
        let reach = Self.reach, side = Self.side
        return pixels.withUnsafeBufferPointer { mine in
            // The middle first, because nearly every place differs there already.
            guard Self.areAlike(mine[side * reach + reach], picture.start[y * picture.row + x]) else { return false }
            for line in 0..<side {
                let theirs = picture.start + (y - reach + line) * picture.row + x - reach
                for column in 0..<side where !Self.areAlike(mine[line * side + column], theirs[column]) { return false }
            }
            return true
        }
    }

    /// The same thing is never drawn exactly the same twice.
    private static func areAlike(_ a: UInt32, _ b: UInt32) -> Bool {
        if a == b { return true }
        for shift in [0, 8, 16] as [UInt32] where abs(Int(a >> shift & 0xFF) - Int(b >> shift & 0xFF)) > 14 { return false }
        return true
    }
}
