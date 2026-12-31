import AppKit
import SwiftUI

/// The colours and the type. Lime is the only accent, and there is never more than one lime thing on the notch.
enum Ink {
    static let ground = Color.black
    static let ink = color(0xECE8DF)
    static let muted = color(0x8E8A80)
    static let hairline = color(0x2E2D29)
    static let lime = color(0xC5F24A)
    static let onLime = color(0x111110)
    /// The cells of the voice meter, from silent to loud.
    static let cells = [color(0x1E1E1B), color(0x34362C), color(0x525C2E), color(0x7F9A34)]

    static func sans(_ size: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont { font("Geist", size, weight) }
    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont { font("Geist Mono", size, weight) }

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
