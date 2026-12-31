/// The Mac, as the loop knows it. Tests use a pretend one.
public protocol Desk: Sendable {
    /// What is on the screen now, once it has stopped moving.
    func see() async throws -> Scene
    /// Carries out one step that does something. It makes sure first that what it aims at is still there.
    func carryOut(_ step: Step, in scene: Scene) async throws
    /// Whether the last step has changed something on the screen. It waits for that a moment, because apps take their time.
    func hasReacted() async -> Bool
    /// Returns once the person has left the mouse and the keyboard alone for a moment.
    func waitForPerson() async
}

public enum DeskError: Error, Equatable {
    /// Somebody said stop. The work is over.
    case stopped
    /// The person used the mouse or the keyboard. They go first, and afterwards the work goes on from what is there.
    case person
    /// What the step aims at has gone, or something else is in front. Holds what happened, in words for the model.
    case changed(String)
    /// It cannot be done, or must not be. Holds why, in words for the model.
    case refused(String)
}
