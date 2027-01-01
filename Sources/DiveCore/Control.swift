import CoreGraphics

/// Something on the screen that can be clicked or typed into.
public struct Control: Codable, Equatable, Sendable {
    /// In plain words, such as "button" or "link".
    public let kind: String
    /// Empty when the app gives it no name.
    public let name: String
    /// In global points, with the origin at the top left.
    public let frame: CGRect
    /// The beginning of what a field holds. Nil for everything else, and always for passwords.
    public let text: String?
    /// What a field shows while it is empty, such as MM/DD/YYYY. Nil when that is its name.
    public let hint: String?

    public init(kind: String, name: String, frame: CGRect, text: String? = nil, hint: String? = nil) {
        (self.kind, self.name, self.frame, self.text, self.hint) = (kind, name, frame, text, hint)
    }
}
