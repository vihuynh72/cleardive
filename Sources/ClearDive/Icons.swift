import SwiftUI

/// A row lies 8 points inside the notch, and its corners follow those of the notch.
enum Shelf {
    static let row: CGFloat = 36, inset: CGFloat = 8, corner: CGFloat = 8
}

/// All of them have one size and lines as strong as the letters, in a box of the same width, so the words beside them stand in one
/// column.
struct Icon: View {
    let name: String, size: CGFloat

    init(_ name: String, size: CGFloat = 13) { (self.name, self.size) = (name, size) }

    var body: some View { Image(systemName: name).font(.system(size: size, weight: .semibold)).frame(width: 18, height: 18).accessibilityHidden(true) }
}

/// An icon to press.
struct IconButton: View {
    let icon: String, name: String
    /// For one that is a switch.
    var isOn = false
    var onHover: (Bool) -> Void = { _ in }
    let act: () -> Void
    @State private var isOver = false

    var body: some View {
        Button(action: act) {
            Icon(icon, size: 14).foregroundStyle(isOver || isOn ? Ink.ink : Ink.muted)
                .frame(width: 28, height: 28)
                .background(isOver ? Ink.raised : .clear, in: .rect(cornerRadius: Shelf.corner))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isOver = $0; onHover($0) }
        .accessibilityLabel(name)
    }
}
