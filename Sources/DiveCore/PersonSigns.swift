import Foundation

/// Decides what the person's own input means. Times are in seconds.
public struct PersonSigns: Sendable {
    public enum Sign: Sendable {
        /// Escape twice within one second.
        case stop
        /// A click, a key or a scroll, which can change what is on the screen.
        case used
        /// Only the pointer moved.
        case moved
    }

    private var escapeTime: TimeInterval?
    private var moves: [(time: TimeInterval, distance: Double)] = []

    public init() {}

    /// A held key repeats by itself, which is not a second press.
    public mutating func key(_ code: UInt16, isRepeat: Bool, at time: TimeInterval) -> Sign {
        guard !isRepeat else { return .used }
        guard KeyChord.Key.code(code) == KeyChord.escape.key else {
            escapeTime = nil
            return .used
        }
        if let first = escapeTime, time - first <= 1 {
            escapeTime = nil
            return .stop
        }
        escapeTime = time
        return .used
    }

    /// Takes the distance rather than the place, because the hands move the pointer too.
    public mutating func moved(by distance: Double, at time: TimeInterval) -> Sign? {
        moves.removeAll { time - $0.time > 0.5 }
        moves.append((time, distance))
        guard moves.reduce(0, { $0 + $1.distance }) > 8 else { return nil }
        moves.removeAll()
        return .moved
    }
}
