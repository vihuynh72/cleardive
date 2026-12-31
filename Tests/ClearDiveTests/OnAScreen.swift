import AppKit
import Testing

extension Trait where Self == ConditionTrait {
    /// For tests that make events, open windows, keep keys or put up a fence. Inside a fence there is no screen, macOS lets the first of
    /// them wait for ever, and it allows no second fence.
    static var onAScreen: Self { .enabled(if: !NSScreen.screens.isEmpty) }
}
