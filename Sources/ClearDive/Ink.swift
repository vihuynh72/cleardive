import AppKit
import SwiftUI

/// The colours and the type. Lime is the only accent, and there is never more than one lime thing on the notch.
enum Ink {
    static let ground = Color.black
    static let ink = color(0xECE8DF)
    static let muted = color(0x8E8A80)
    static let hairline = color(0x2E2D29)
    /// What lies under the pointer, and what counts even less than the quiet words.
    static let raised = color(0x1E1D1A), faint = color(0x66635B)
    static let lime = color(0xC5F24A)
    static let onLime = color(0x111110)

    static let main = sans(16), quiet = sans(13), block = sans(13, .semibold), number = mono(12)

    static func sans(_ size: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont { font("Geist", size, weight) }
    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont { font("Geist Mono", size, weight) }

    /// A number and its unit, such as "12 s" or "1 of 3". A space in the mono is as wide as a digit, so they stand closer.
    static func figure(_ text: String) -> Text {
        let space = AttributedString(" ", attributes: AttributeContainer().kern(-3.7))
        var figure = text.split(separator: " ").map { AttributedString($0) }.reduce(AttributedString()) { $0.characters.isEmpty ? $1 : $0 + space + $1 }
        figure.font = Font(number)
        return Text(figure)
    }

    private static func font(_ family: String, _ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let wanted = NSFontDescriptor(fontAttributes: [.family: family, .traits: [NSFontDescriptor.TraitKey.weight: weight]])
        return NSFont(descriptor: wanted, size: size) ?? .systemFont(ofSize: size, weight: weight)
    }

    private static func color(_ hex: Int) -> Color {
        Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension Font {
    init(_ font: NSFont) { self.init(font as CTFont) }
}
