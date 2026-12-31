import Synchronization

/// Decides whether work that has started may go on. A stop makes every earlier ticket worthless.
public final class Gate: Sendable {
    public struct Ticket: Equatable, Sendable {
        fileprivate let stops: Int
    }

    private let stops = Atomic(0)

    public init() {}

    public func ticket() -> Ticket {
        Ticket(stops: stops.load(ordering: .acquiring))
    }

    /// Safe to call from any thread, and never waits.
    public func stop() {
        stops.add(1, ordering: .acquiringAndReleasing)
    }

    /// One atomic read, so it can be asked before every event.
    public func isOpen(_ ticket: Ticket) -> Bool {
        ticket == self.ticket()
    }
}
