import Foundation

public struct Modifiers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = Modifiers(rawValue: 1)
    public static let option = Modifiers(rawValue: 2)
    public static let shift = Modifiers(rawValue: 4)
    public static let command = Modifiers(rawValue: 8)
}

extension Modifiers {
    /// Reads "cmd" or "cmd+shift".
    init?(_ text: some StringProtocol) {
        let held = text.lowercased().split(separator: "+").map { KeyChord.modifierNames[String($0)] }
        guard !held.isEmpty, !held.contains(nil) else { return nil }
        self = Modifiers(held.compactMap { $0 })
    }
}

/// The numbers are the NX_KEYTYPE values that macOS gives these keys.
public enum MediaKey: Int, Sendable {
    case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7, playPause = 16, next = 17, previous = 18
}

/// A key with the modifiers held while it is pressed, such as "cmd+shift+t" or "page down".
public struct KeyChord: Equatable, Sendable {
    public enum Key: Equatable, Sendable {
        /// A key that has the same number on every keyboard layout.
        case code(UInt16)
        /// A key that has to be looked up in the person's layout.
        case character(String)
        case media(MediaKey)
    }

    public static let escape = try! KeyChord("escape")
    public static let selectAll = try! KeyChord("cmd+a")

    public let modifiers: Modifiers
    public let key: Key

    public init(_ text: String) throws {
        var names = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        // "+" and "cmd++" mean the plus key itself.
        if names.suffix(2) == ["", ""] { names.replaceSubrange((names.count - 2)..., with: ["+"]) }
        let last = names.removeLast()

        var held: Modifiers = []
        for name in names {
            guard let modifier = Self.modifierNames[name] else {
                throw ActionError.refused("\"\(name)\" in \"\(text)\" is not a key that can be held.")
            }
            held.insert(modifier)
        }
        guard let key = Self.key(named: last) else {
            throw ActionError.refused(last.isEmpty || Self.modifierNames[last] != nil
                ? "\"\(text)\" needs a key to press, as in \"cmd+c\"."
                : "There is no key called \"\(last)\".")
        }
        if case .media = key, !held.isEmpty {
            throw ActionError.refused("\"\(last)\" cannot be combined with other keys.")
        }
        modifiers = held
        self.key = key
    }

    /// The way menus write it: ⇧⌘S for "cmd+shift+s".
    public var signs: String {
        let held = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")] as [(Modifiers, String)]
        let name = switch key {
        case .character(let character): character
        case .code(let code): Self.codes.filter { $0.value == code }.map(\.key).max { $0.count < $1.count } ?? ""
        case .media(.next): "⏭\u{FE0E}"
        case .media(.previous): "⏮\u{FE0E}"
        case .media(let media): "\(media)"
        }
        return held.filter { modifiers.contains($0.0) }.map(\.1).joined() + name.capitalized
    }

    private static func key(named name: String) -> Key? {
        if name.count == 1 { return .character(name) }
        let plain = name.filter { !" _-".contains($0) }.replacingOccurrences(of: "arrow", with: "")
        if let code = codes[plain] { return .code(code) }
        return mediaKeys[plain].map { .media($0) }
    }

    fileprivate static let modifierNames: [String: Modifiers] = [
        "ctrl": .control, "control": .control, "alt": .option, "opt": .option, "option": .option,
        "shift": .shift, "cmd": .command, "command": .command,
    ]

    private static let codes: [String: UInt16] = [
        "return": 36, "enter": 36, "tab": 48, "space": 49, "escape": 53, "esc": 53,
        "delete": 51, "backspace": 51, "forwarddelete": 117,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111,
    ]

    private static let mediaKeys: [String: MediaKey] = [
        "play": .playPause, "pause": .playPause, "playpause": .playPause, "play/pause": .playPause,
        "volumeup": .volumeUp, "volumedown": .volumeDown, "mute": .mute,
        "brightnessup": .brightnessUp, "brightnessdown": .brightnessDown, "nexttrack": .next, "previoustrack": .previous,
    ]
}
