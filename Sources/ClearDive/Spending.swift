import DiveCore
import Foundation
import Synchronization

/// What the keys have cost this month, and what they may. Nothing else is kept: not what for, nor when.
final class Spending: Sendable {
    private struct Saved: Codable, Equatable { var month = "", dollars = 0.0, cap = 10 }
    /// The last one is the most that anybody can choose.
    static let caps = [5, 10, 25, 50]
    nonisolated(unsafe) private let defaults: UserDefaults
    private let saved: Mutex<Saved>, guesses: Mutex<Bool>, now: @Sendable () -> Date
    /// Called once when four fifths of the cap are spent.
    let onNear = Mutex<@Sendable (String) -> Void> { _ in }

    init(_ defaults: UserDefaults, isGuess: Bool = false, now: @escaping @Sendable () -> Date = { .now }) {
        (self.defaults, self.now) = (defaults, now)
        guesses = Mutex(isGuess)
        saved = Mutex(defaults.data(forKey: "spending").flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved())
    }

    /// A new month begins at nothing.
    private func change<T>(_ act: (inout Saved) -> T) -> T {
        saved.withLock { saved in
            let before = saved, month = now().formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month())
            defer { if saved != before { defaults.set(try? JSONEncoder().encode(saved), forKey: "spending") } }
            if saved.month != month { (saved.month, saved.dollars) = (month, 0) }
            return act(&saved)
        }
    }

    /// Such as "$1.20 of $50", and "about" when some of it is a guess.
    var standing: String { (guesses.withLock { $0 } ? "about " : "") + change { String(format: "$%.2f of $%d", $0.dollars, $0.cap) } }

    func nextCap() { change { saved in saved.cap = Self.caps.first { $0 > saved.cap } ?? Self.caps[0] } }

    func add(_ cost: (dollars: Double, isSure: Bool)) {
        if !cost.isSure { guesses.withLock { $0 = true } }
        let (before, after, cap) = change { saved in
            defer { saved.dollars += max(0, cost.dollars) }
            return (saved.dollars, saved.dollars + cost.dollars, Double(saved.cap))
        }
        if before < cap * 0.8, after >= cap * 0.8 { onNear.withLock { $0 }("Your keys have cost \(standing) this month") }
    }

    /// Before each question, so nothing that goes on on the screen is cut in the middle.
    func check() throws {
        if !change({ $0.dollars >= Double(min($0.cap, Self.caps.last!)) }) { return }
        throw DriverError.limit("Your keys have cost \(standing) this month, so the cap is reached, but Claude on your plan or a model on this Mac goes on for free")
    }
}
