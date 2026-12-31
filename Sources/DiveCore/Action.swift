import CoreGraphics
import Foundation

public enum MouseButton: Sendable {
    case left, right, middle
}

/// One thing the hands can do. Places are global points with the origin at the top left.
public enum Action: Equatable, Sendable {
    case move(to: CGPoint)
    case click(at: CGPoint, button: MouseButton = .left, count: Int = 1, holding: Modifiers = [])
    case drag(from: CGPoint, to: CGPoint)
    /// In pixels. A positive `dy` shows what is further down, a positive `dx` what is further right.
    case scroll(dx: Int32, dy: Int32, at: CGPoint? = nil)
    case press(KeyChord)
    case type(String)
    /// In one go and through the clipboard. In an editor for programs, typed lines would get an indent on top of their own.
    case paste(Answer.Text)

    /// Where it needs the pointer.
    public var places: [CGPoint] {
        switch self {
        case .move(let place), .click(let place, _, _, _): [place]
        case .drag(let start, let end): [start, end]
        case .scroll(_, _, let place): place.map { [$0] } ?? []
        case .press, .type, .paste: []
        }
    }
}

public enum ActionError: LocalizedError, Equatable {
    case stopped
    case refused(String)

    public var errorDescription: String? {
        switch self {
        case .stopped: "Stopped."
        case .refused(let reason): reason
        }
    }
}

/// Cuts text into what one key event can carry: at most 20 UTF-16 units, never half a surrogate pair.
public func typingPieces(of text: some StringProtocol) -> [[UInt16]] {
    // Menus and games understand only single letters. For a long text that would take too long.
    text.utf16.count <= 60 ? text.flatMap { pieces(of: String($0)) } : pieces(of: text)
}

private func pieces(of text: some StringProtocol) -> [[UInt16]] {
    var pieces: [[UInt16]] = []
    var rest = Array(text.utf16)[...]
    while !rest.isEmpty {
        var piece = rest.prefix(20)
        if piece.count < rest.count, UTF16.isLeadSurrogate(piece.last!) { piece.removeLast() }
        pieces.append(Array(piece))
        rest = rest.dropFirst(piece.count)
    }
    return pieces
}
