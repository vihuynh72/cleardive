import DiveCore
import Foundation

/// The large speech model that Downstroke has in memory, asked through a port of this Mac. Two copies of it would take too much room.
struct LargeEars: Sendable {
    /// The question is a byte with the version and then the sound as Int16. The answer is the text, or nothing when it cannot.
    private static let version: UInt8 = 1
    /// A port mixes up who waits for which answer when two threads ask at once.
    private static let queue = DispatchQueue(label: "cleardive.ears", qos: .userInitiated)

    var name = "dev.vihuynh72.downstroke.ears"

    /// What it hears, or else what `small` does.
    func read(_ sound: [Float], orElse small: @Sendable () async throws -> String) async rethrows -> String {
        if let text = await ask(sound) { return text }
        return try await small()
    }

    /// The large model frees its memory when nobody has used it for a minute, and comes back in a third of a second. A question without
    /// sound brings it back before the sentence is over.
    func getReady() { Self.queue.async { _ = answer(to: [], until: .now + .seconds(2)) } }

    /// Nil when there is no port, when it cannot, and when it takes longer than half a second and a tenth of the sound.
    private func ask(_ sound: [Float]) async -> String? {
        let end = ContinuousClock.now + .seconds(0.5 + Double(sound.count) / Double(SpeechTurns.sampleRate) / 10)
        return await withCheckedContinuation { asked in
            Self.queue.async {
                asked.resume(returning: answer(to: sound, until: end))
            }
        }
    }

    private func answer(to sound: [Float], until end: ContinuousClock.Instant) -> String? {
        guard let port = CFMessagePortCreateRemote(nil, name as CFString) else { return nil }
        let samples = sound.map { Int16(max(-32_768, min(32_767, $0 * 32_768))).littleEndian }
        let question = Data([Self.version]) + samples.withUnsafeBytes { Data($0) }
        // Whoever asked before can have used up the time.
        let left = (end - .now) / .seconds(1)
        guard left > 0 else { return nil }
        var answer: Unmanaged<CFData>?
        // Sending waits only behind questions that nobody takes, and then there will be no answer either.
        guard CFMessagePortSendRequest(port, 0, question as CFData, 0, left, "answer" as CFString, &answer) == kCFMessagePortSuccess,
              let data = answer?.takeRetainedValue() as Data?, !data.isEmpty else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
