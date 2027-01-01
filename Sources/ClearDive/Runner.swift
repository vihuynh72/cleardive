import DiveCore

/// Carries out requests, one after the other, until they are done or somebody says stop.
@MainActor
final class Runner {
    private let gate: Gate
    private let hands: Hands
    let watch: PersonWatch?
    private var last: Task<Void, Error>?

    /// `onEscape` is called when the person pressed Escape to stop.
    convenience init(onEscape: @escaping @MainActor @Sendable () -> Void = {}) {
        let gate = Gate()
        let watch = PersonWatch { sign in
            gate.stop()
            if sign == .stop { Task { @MainActor in onEscape() } }
        }
        self.init(gate: gate, hands: Hands(gate: gate, travelled: { watch.travelled }), watch: watch)
    }

    /// Tests pass no watch, so that they never see the person's real input.
    init(gate: Gate, hands: Hands, watch: PersonWatch?) {
        self.gate = gate
        self.hands = hands
        self.watch = watch
    }

    /// Take one when a request starts, so that a stop counts from that moment on.
    func ticket() -> Gate.Ticket { gate.ticket() }

    func isOpen(_ ticket: Gate.Ticket) -> Bool { gate.isOpen(ticket) }

    /// The same for somebody on another thread, who asks right before they do something.
    func check(_ ticket: Gate.Ticket) -> @Sendable () -> Bool { { [gate] in gate.isOpen(ticket) } }

    func stop() { gate.stop() }

    func giveClipboardBack() { hands.giveClipboardBack() }

    /// Throws `ActionError.stopped` when a stop, or the person's own input, came in between.
    /// Work that gives the pointer back leaves it where the person has it, so they may move it meanwhile.
    func run(_ actions: [Action], ticket: Gate.Ticket, givingPointerBack: Bool = false) async throws {
        try await work(usesPointer: !givingPointerBack) { [self] in
            for action in actions { try await perform(action, ticket, givingPointerBack) }
        }
    }

    /// Asks for the next action after each pause, until there is none or somebody says stop.
    func keepRunning(every pause: Duration, ticket: Gate.Ticket,
                     _ next: @escaping @MainActor () -> Action?) async throws {
        try await work(usesPointer: true) { [self] in
            while let action = next() {
                try await perform(action, ticket, false)
                try await Task.sleep(for: pause, tolerance: .zero)
            }
        }
    }

    /// Lets time go by in which a stop, or the person's own click or key, can still prevent what comes next.
    func hold(for time: Duration, ticket: Gate.Ticket) async throws {
        try await work(usesPointer: false) { [gate] in
            let end = ContinuousClock.now + time
            while .now < end {
                guard gate.isOpen(ticket) else { throw ActionError.stopped }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    private func work(usesPointer: Bool, _ body: @escaping @MainActor () async throws -> Void) async throws {
        // The permission can arrive while the app runs, so this is tried again until it works.
        _ = watch?.start()
        let earlier = last
        let work = Task {
            _ = await earlier?.result
            watch?.begin(usesPointer: usesPointer)
            defer { watch?.end(usesPointer: usesPointer) }
            try await body()
        }
        last = work
        try await work.value
    }

    private func perform(_ action: Action, _ ticket: Gate.Ticket, _ givingPointerBack: Bool) async throws {
        watch?.handsPressEscape = action == .press(.escape)
        defer { watch?.handsPressEscape = false }
        try await hands.perform(action, ticket: ticket, givingPointerBack: givingPointerBack)
    }
}
