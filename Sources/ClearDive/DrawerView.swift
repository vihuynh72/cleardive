import DiveCore
import SwiftUI

/// Draws the page of the drawer that is on show. It is as high as what stands on it, and the notch grows along.
struct DrawerView: View {
    @ObservedObject var drawer: Drawer
    /// Whether the notch has its lime corner, which takes some room at the lower right.
    var hasCorner = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if let page = drawer.way.last {
                let sheet = drawer.sheet(of: page)
                VStack(alignment: .leading, spacing: 0) {
                    Hairline().padding(.top, -6)
                    if !sheet.title.isEmpty { title(sheet) }
                    lines(sheet.top)
                    if !sheet.list.isEmpty { Scroller { lines(sheet.list) } }
                    lines(sheet.bottom)
                }
                .padding(.bottom, hasCorner ? 2 * Shelf.inset : Shelf.inset)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { drawer.notch.drawer = $0 }
                .id(drawer.way.count)
                .transition(.asymmetric(insertion: reduceMotion ? .opacity : .offset(x: drawer.goesIn ? 24 : -24).combined(with: .opacity), removal: .identity))
            }
        }
        .font(Font(Ink.quiet))
    }

    /// The way back, and what can be done with the whole page.
    private func title(_ sheet: Drawer.Sheet) -> some View {
        HStack(spacing: 0) {
            Button(action: drawer.back) {
                HStack(spacing: 10) {
                    Icon("chevron.left", size: 11).foregroundStyle(Ink.muted)
                    Text(sheet.title).font(Font(Ink.block)).foregroundStyle(Ink.ink).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(height: Shelf.row).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back from \(sheet.title)")
            if let corner = sheet.corner { IconButton(icon: corner.icon, name: corner.name, act: corner.act) }
        }
        .padding(.leading, 16).padding(.trailing, 10)
    }

    private func lines(_ items: [Drawer.Item]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            switch item {
            case .row(let icon, let name, let value, let isFigure, let end, let act):
                DrawerRow(icon: icon, name: name, value: value, isFigure: isFigure, end: end, act: act)
            case .choice(let name, let value, let isChosen, let act):
                DrawerRow(icon: isChosen ? "largecircle.fill.circle" : "circle", name: name, value: value, isLit: isChosen, act: act)
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
            case .text(let text, let icon, let isQuiet): words(text, icon: icon, isQuiet ? Ink.muted : Ink.ink)
            case .fact(let fact, let forget): FactRow(fact: fact, forget: forget)
            case .heading(let text):
                Text(text).foregroundStyle(Ink.faint).padding(.leading, 16).padding(.top, 10).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            case .line: Hairline()
            }
        }
    }

    private func words(_ text: String, icon: String?, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.muted).frame(width: 18).accessibilityHidden(true) }
            Text(text).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 5)
    }
}

/// An icon, what it is, and its value at the right.
private struct DrawerRow: View {
    let icon: String, name: String, value: String
    /// `isLit` for an icon that says that something counts.
    var isFigure = false, isLit = false, end = Drawer.Item.End.none
    let act: () -> Void
    @State private var isOver = false

    var body: some View {
        Button(action: act) {
            HStack(spacing: 10) {
                Icon(icon).foregroundStyle(isOver || isLit ? Ink.ink : Ink.muted)
                Text(name).foregroundStyle(Ink.ink).lineLimit(1)
                Spacer(minLength: 0)
                // Half a number says nothing. Of two words the longer one gives way.
                if isFigure { Ink.figure(value).foregroundStyle(Ink.muted).fixedSize() } else if !value.isEmpty {
                    Text(value).foregroundStyle(Ink.muted).lineLimit(1).truncationMode(.middle)
                }
                switch end {
                case .none: EmptyView()
                case .page: Icon("chevron.right", size: 10).foregroundStyle(Ink.faint).frame(width: 8)
                case .isOn(let isOn): Switch(isOn: isOn)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: Shelf.row)
            .background(isOver ? Ink.raised : .clear, in: .rect(cornerRadius: Shelf.corner))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isOver = $0 }
        .padding(.horizontal, Shelf.inset)
        .accessibilityLabel(name)
        .accessibilityValue(spoken)
    }

    private var spoken: String { if case .isOn(let isOn) = end { isOn ? "on" : "off" } else { value } }
}

/// Off-white when it is on, and never lime, because there can be several.
private struct Switch: View {
    let isOn: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 5).fill(isOn ? Ink.ink : Ink.hairline).frame(width: 28, height: 16)
            .overlay(alignment: isOn ? .trailing : .leading) {
                RoundedRectangle(cornerRadius: 3).fill(isOn ? Ink.ground : Ink.muted).frame(width: 12, height: 12).padding(2)
            }
            .animation(.notch(0.16), value: isOn)
    }
}

private struct FactRow: View {
    let fact: String, forget: () -> Void
    @State private var isOver = false

    var body: some View {
        // When and from where it is known matters less than what it is.
        let parts = fact.replacing(#/ \([^()]*\)$/#, with: "").split(separator: ": ", maxSplits: 1).map(String.init)
        (parts.count > 1 ? Text("\(Text(parts[0]).foregroundStyle(Ink.ink))  \(parts[1])") : Text(parts.first ?? ""))
            .foregroundStyle(parts.count > 1 ? Ink.muted : Ink.ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .overlay(alignment: .topTrailing) {
                Button(action: forget) {
                    Icon("trash", size: 12).foregroundStyle(Ink.ink).frame(width: 28, height: 28).padding(.leading, 16)
                        .background(LinearGradient(colors: [Ink.raised.opacity(0), Ink.raised, Ink.raised], startPoint: .leading, endPoint: .trailing))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .opacity(isOver ? 1 : 0)
                .accessibilityLabel("Forget \(parts.first ?? "")")
            }
            .background(isOver ? Ink.raised : .clear, in: .rect(cornerRadius: Shelf.corner))
            .clipShape(.rect(cornerRadius: Shelf.corner))
            .onHover { isOver = $0 }
            .padding(.horizontal, Shelf.inset)
    }
}

/// Between two groups.
private struct Hairline: View {
    var body: some View { Rectangle().fill(Ink.raised).frame(height: 1).padding(.horizontal, 16).padding(.vertical, 6) }
}

/// As high as what is in it, up to a height that leaves the screen to the person.
private struct Scroller<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 0
    /// Eight rows, and half of the next one, which says that there is more.
    private static var most: CGFloat { 8.5 * Shelf.row }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0, content: content).frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, Self.most))
        .mask {
            LinearGradient(stops: [.init(color: .black, location: height > Self.most ? 0.88 : 1), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
        }
    }
}
