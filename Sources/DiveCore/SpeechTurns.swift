import Foundation

/// Follows a voice: when somebody starts to talk, how long it has been silent since, and how long no new word has come.
/// Time is counted in audio, not on a clock, so a late buffer never changes a decision.
public struct SpeechTurns: Sendable {
    public enum Step: Equatable, Sendable {
        /// Nobody is talking.
        case waiting
        /// Nobody has said a word for 30 seconds. Comes again after every 30 more.
        case quiet
        /// Somebody is talking, or has gone quiet in a sentence that may go on.
        case speaking
    }

    public static let sampleRate = 16_000
    static let quietAfter = 30.0
    /// In frames, 80 ms. A key or a click is over by then, and no word is.
    private static let shortestVoice = 4

    private static let frame = sampleRate / 50
    private static let quietest: Float = -65

    private var pending: [Float] = []
    /// Room noise in dB: it follows a drop at once and a rise slowly.
    private var floor = quietest
    private var speaking = false
    /// How many loud frames there were in a row.
    private var loudFrames = 0
    private var text = ""
    private var silentFrames = 0
    private var framesSinceWords = 0
    private var framesSinceNewText = 0

    public init() {}

    /// The seconds since the last loud sound.
    public var silence: Double { Self.seconds(silentFrames) }
    /// The seconds since the last new word of the sentence, or 0 while there is none.
    public var sameWords: Double { text.isEmpty ? 0 : Self.seconds(framesSinceWords) }
    /// The same, but a sound after a pause does not start it again, because it may be a key or a chair.
    public var sinceWord: Double { text.isEmpty ? 0 : Self.seconds(framesSinceNewText) }

    /// Takes the next 16 kHz samples.
    public mutating func hear(_ samples: [Float]) -> Step {
        pending += samples
        var used = 0
        defer { pending.removeFirst(used) }
        while pending.count - used >= Self.frame {
            loudFrames = isLoud(pending[used..<used + Self.frame]) ? loudFrames + 1 : 0
            used += Self.frame
            let isVoice = loudFrames >= Self.shortestVoice
            // After a pause a new word is on its way.
            if isVoice, silence >= 0.3, !text.isEmpty { framesSinceWords = 0 }
            silentFrames = isVoice ? 0 : silentFrames + 1
            framesSinceWords += 1
            framesSinceNewText += 1
            if isVoice { speaking = true }
        }
        if framesSinceWords >= Self.frames(Self.quietAfter) {
            framesSinceWords = 0
            speaking = false
            return .quiet
        }
        return speaking ? .speaking : .waiting
    }

    /// From here on somebody listens, so the time without a word begins again.
    public mutating func wake() { framesSinceWords = 0 }

    /// Takes the words of the sentence so far.
    public mutating func read(_ newText: String) {
        guard newText != text else { return }
        text = newText
        (framesSinceWords, framesSinceNewText) = (0, 0)
    }

    /// Ends the sentence. Returns how many of the last samples hold none of it.
    public mutating func end() -> Int {
        // In a loud room there is no silence. A word can show before it is fully spoken, so after a second without
        // a new one only the last half second is surely free of it.
        let free = sameWords >= 1 ? max(silentFrames, Self.frames(0.5)) : silentFrames
        speaking = false
        loudFrames = 0
        text = ""
        return free * Self.frame + pending.count
    }

    private mutating func isLoud(_ samples: ArraySlice<Float>) -> Bool {
        let power = samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)
        let level = 10 * log10(power + 1e-10)
        floor = max(Self.quietest, min(level, floor + 0.06))
        return level > floor + 10
    }

    private static func frames(_ seconds: Double) -> Int { Int((seconds * Double(sampleRate / frame)).rounded()) }
    private static func seconds(_ frames: Int) -> Double { Double(frames) / Double(sampleRate / frame) }
}
