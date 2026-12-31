import DiveCore

/// Carries out requests, one after the other, until they are done or somebody says stop.
@MainActor
final class Runner {
    private let gate: Gate
    private let hands: Hands
    private let watch: PersonWatch?
    private var last: Task<Void, Error>?

    convenience init() {
        let gate = Gate()
        self.init(gate: gate, hands: Hands(gate: gate), watch: PersonWatch { _ in gate.stop() })
    }

    /// Tests pass no watch, so that they never see the person's real input.
    init(gate: Gate, hands: Hands, watch: PersonWatch?) {
        self.gate = gate
        self.hands = hands
        self.watch = watch
    }

    /// Take one when a request starts, so that a stop counts from that moment on.
    func ticket() -> Gate.Ticket { gate.ticket() }

    func stop() { gate.stop() }

    /// Throws `ActionError.stopped` when a stop, or the person's own input, came in between.
    func run(_ actions: [Action], ticket: Gate.Ticket) async throws {
        try await work { [self] in
            for action in actions { try await perform(action, ticket) }
        }
    }

    /// Asks for the next action after each pause, until there is none or somebody says stop.
    func keepRunning(every pause: Duration, ticket: Gate.Ticket,
                     _ next: @escaping @MainActor () -> Action?) async throws {
        try await work { [self] in
            while let action = next() {
                try await perform(action, ticket)
                try await Task.sleep(for: pause, tolerance: .zero)
            }
        }
    }

    private func work(_ body: @escaping @MainActor () async throws -> Void) async throws {
        // The permission can arrive while the app runs, so this is tried again until it works.
        _ = watch?.start()
        let earlier = last
        let work = Task {
            _ = await earlier?.result
            watch?.working = true
            defer { watch?.working = false }
            try await body()
        }
        last = work
        try await work.value
    }

    private func perform(_ action: Action, _ ticket: Gate.Ticket) async throws {
        watch?.handsPressEscape = action == .press(.escape)
        defer { watch?.handsPressEscape = false }
        try await hands.perform(action, ticket: ticket)
    }
}
