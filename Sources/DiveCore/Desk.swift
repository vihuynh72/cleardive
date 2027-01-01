import Foundation

/// The Mac, as the loop knows it. Tests use a pretend one.
public protocol Desk: Sendable {
    /// What is on the screen now, once it has stopped moving. Throws `person` while macOS waits for an answer of theirs.
    func see() async throws -> Scene
    /// Carries out one step that does something. It makes sure first that what it aims at is still there.
    func carryOut(_ step: Step, in scene: Scene) async throws
    /// The whole text of the page or document in front, also what is not in view. Nil when the app does not give it away, and
    /// `refused` when it has to be looked for somewhere else.
    func text() async throws -> String?
    /// Whatever stands there now, with the texts, only to find out whether that changes. Empty when nobody can say.
    func standing() async -> [Control]
    /// Whether the last step has changed something on the screen. It waits for that a moment, because apps take their time.
    func hasReacted() async -> Bool
    /// Returns once the person has left the mouse and the keyboard alone for a moment, and has answered what macOS asks.
    func waitForPerson() async
    /// Shows what a careful step is about to change, for as long as it can still be stopped.
    func giveNotice(of step: Step, in scene: Scene, for time: Duration) async throws
}

extension Desk {
    public func text() async throws -> String? { nil }
    public func standing() async -> [Control] { [] }
    public func giveNotice(of step: Step, in scene: Scene, for time: Duration) async throws { try await Task.sleep(for: time) }
}

public enum DeskError: LocalizedError, Equatable {
    /// Somebody said stop. The work is over.
    case stopped
    /// The person used the mouse or the keyboard, or has to. They go first, and afterwards the work goes on from what is there.
    case person
    /// What the step aims at has gone, or something else is in front. Holds what happened, in words for the model.
    case changed(String)
    /// It cannot be done, or must not be. Holds why, in words for the model.
    case refused(String)

    public var errorDescription: String? {
        switch self {
        case .changed(let why), .refused(let why): why
        case .stopped, .person: nil
        }
    }
}
