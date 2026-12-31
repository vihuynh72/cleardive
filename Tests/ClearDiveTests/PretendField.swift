import Carbon.HIToolbox
import CoreGraphics
@testable import ClearDive
import DiveCore

/// A text field that does what the keys say.
@MainActor final class PretendField: TextPlace {
    private let recorder: HandsTests.Recorder
    private var letters: [Character] = [], selected = 0..<0, seen = 0
    /// Whether it has the keyboard, whether it tells what it holds, and whether it lets somebody else select.
    var isThere = true, isBlind = false, isStubborn = false
    /// Whether every word opens a list of proposals, which has the keyboard until somebody presses Escape.
    var hasProposals = false
    /// How often a key has taken something away.
    private(set) var deleted = 0

    init(_ recorder: HandsTests.Recorder) { self.recorder = recorder }

    var text: String {
        catchUp()
        return String(letters)
    }

    /// The person writes something themselves.
    func write(_ text: String) {
        catchUp()
        letters.replaceSubrange(selected, with: text)
        selected = selected.lowerBound + text.count..<selected.lowerBound + text.count
    }

    private func catchUp() {
        let all = recorder.all
        for event in all[seen...] where event.type == .keyDown {
            switch Int(event.getIntegerValueField(.keyboardEventKeycode)) {
            case kVK_Delete:
                if selected.isEmpty, selected.lowerBound > 0 { selected = selected.lowerBound - 1..<selected.lowerBound }
                put("")
                deleted += 1
            case kVK_Return: put("\n")
            case kVK_Tab: put("\t")
            case kVK_Escape where hasProposals: isThere = true
            case kVK_RightArrow: selected = selected.upperBound + 1..<selected.upperBound + 1
            case 0:
                var units = [UInt16](repeating: 0, count: 40), count = 0
                event.keyboardGetUnicodeString(maxStringLength: 40, actualStringLength: &count, unicodeString: &units)
                put(String(decoding: units.prefix(count), as: UTF16.self))
                if hasProposals { isThere = false }
            default: break
            }
        }
        seen = all.count
    }

    private func put(_ text: String) {
        letters.replaceSubrange(selected, with: text)
        selected = selected.lowerBound + text.count..<selected.lowerBound + text.count
    }

    func field() async -> Scribe.Field? {
        catchUp()
        return isThere ? .init(before: isBlind ? nil : String(letters[..<selected.lowerBound])) : nil
    }

    func select(_ text: String, before kept: String) async -> Bool {
        catchUp()
        guard !isStubborn, String(letters[..<selected.lowerBound]).hasSuffix(text + kept) else { return false }
        let start = selected.lowerBound - text.count - kept.count
        selected = start..<start + text.count
        return true
    }

    func text() async -> String? { isBlind ? nil : text }

    /// The person puts something right by hand, and goes back to the end.
    func change(_ old: String, to new: String) {
        catchUp()
        letters = Array(String(letters).replacing(old, with: new))
        selected = letters.count..<letters.count
    }

    func skip(_ kept: String, after text: String) async -> Bool {
        catchUp()
        guard String(letters[selected.upperBound...]).hasPrefix(kept) else { return false }
        selected = selected.upperBound + kept.count..<selected.upperBound + kept.count
        return true
    }
}
