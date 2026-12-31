import Foundation

/// Decides when somebody starts and stops talking, from how loud the audio is and
/// whether the recognized text still changes. Time is counted in audio, not on a clock,
/// so a late buffer never changes a decision.
public struct SpeechTurns: Sendable {
    public enum Step: Equatable, Sendable {
        /// Nobody is talking.
        case waiting
        /// Nobody has said a word for 30 seconds. Comes once, until there are words again.
        case quiet
        /// Somebody is talking, or paused only a moment ago.
        case speaking
        /// The sentence is over. The last `silence` samples heard hold none of it.
        case ended(silence: Int)
    }

    public static let sampleRate = 16_000
    /// The silence that ends a command of up to four words.
    static let shortPause = 0.3
    /// A longer sentence has commas, and at a comma the voice can be down for 400 ms.
    static let longPause = 0.6
    /// In a loud room the level never drops, so text that stopped changing ends the sentence.
    /// It has to outlast a comma and the slow word after it.
    static let settled = 1.5
    static let quietAfter = 30.0

    private static let frame = sampleRate / 50
    private static let quietest: Float = -65

    private var pending: [Float] = []
    /// Room noise in dB: it follows a drop at once and a rise slowly.
    private var floor = quietest
    private var speaking = false
    private var text = ""
    private var silentFrames = 0
    private var framesSinceWords = 0
    private var reportedQuiet = false

    public init() {}

    /// Takes the next 16 kHz samples and the text recognized so far in this sentence.
    public mutating func hear(_ samples: [Float], text newText: String) -> Step {
        pending += samples
        if newText != text {
            text = newText
            heardWords()
        }
        var used = 0
        defer { pending.removeFirst(used) }
        while pending.count - used >= Self.frame {
            let isLoud = isLoud(pending[used..<used + Self.frame])
            used += Self.frame
            silentFrames = isLoud ? 0 : silentFrames + 1
            framesSinceWords += 1
            if isLoud { speaking = true }
            if speaking, let silence = silenceAtEnd {
                speaking = false
                text = ""
                return .ended(silence: silence * Self.frame + pending.count - used)
            }
        }
        if !reportedQuiet && framesSinceWords >= Self.frames(Self.quietAfter) {
            reportedQuiet = true
            speaking = false
            return .quiet
        }
        return speaking ? .speaking : .waiting
    }

    /// Starts the wait for `quiet` again. A short word may first show up in the final text,
    /// which `hear` never sees.
    public mutating func heardWords() {
        framesSinceWords = 0
        reportedQuiet = false
    }

    /// How many of the last frames hold no words, or nil while the sentence goes on.
    private var silenceAtEnd: Int? {
        let isLong = text.split(separator: " ").count > 4
        if silentFrames >= Self.frames(isLong ? Self.longPause : Self.shortPause) { return silentFrames }
        // A word can show before it is fully spoken, so only the last half second is surely free of it.
        if !text.isEmpty && framesSinceWords >= Self.frames(Self.settled) { return Self.frames(0.5) }
        return nil
    }

    private mutating func isLoud(_ samples: ArraySlice<Float>) -> Bool {
        let power = samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)
        let level = 10 * log10(power + 1e-10)
        floor = max(Self.quietest, min(level, floor + 0.06))
        return level > floor + 10
    }

    private static func frames(_ seconds: Double) -> Int {
        Int((seconds * Double(sampleRate / frame)).rounded())
    }
}
