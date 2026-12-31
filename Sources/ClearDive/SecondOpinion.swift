import AVFoundation
import DiveCore
import Speech

/// Hears a sentence again with Apple's recognizer, which can be told what to expect. It stumbles over other words
/// than the main one, so the two together understand more. Like the main one, it runs on this Mac.
actor SecondOpinion {
    private typealias Ear = (transcriber: DictationTranscriber, analyzer: SpeechAnalyzer)
    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(SpeechTurns.sampleRate),
                                              channels: 1, interleaved: true)!
    private let context = AnalysisContext()
    /// Waits for the next sentence. Making one ready takes ten times as long as hearing a sentence with it.
    private var next: Task<Ear, Error>?

    /// `hints` are phrases and names that are likely to be said.
    func prepare(hints: [String]) {
        context.contextualStrings = [.general: hints]
        if next == nil { next = Task { try await ready() } }
    }

    /// Nil when Apple's recognizer is not to be had.
    func text(of sound: [Float]) async -> String? {
        let ear = next ?? Task { try await ready() }
        defer { next = Task { try await ready() } }
        guard let (transcriber, analyzer) = try? await ear.value else { return nil }
        do {
            let input = AsyncStream { $0.yield(AnalyzerInput(buffer: Self.buffer(of: sound))); $0.finish() }
            async let words = transcriber.results.reduce("") { $0 + String($1.text.characters) }
            guard let end = try await analyzer.analyzeSequence(input) else { return nil }
            try await analyzer.finalizeAndFinish(through: end)
            return try await words
        } catch {
            return nil
        }
    }

    private func ready() async throws -> Ear {
        let transcriber = DictationTranscriber(locale: Locale(identifier: "en_US"), preset: .phrase)
        // macOS keeps the model for all apps, and fetches it once if it is not there yet.
        try await AssetInventory.assetInstallationRequest(supporting: [transcriber])?.downloadAndInstall()
        let options = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: options)
        try await analyzer.setContext(context)
        try await analyzer.prepareToAnalyze(in: Self.format)
        return (transcriber, analyzer)
    }

    private static func buffer(of sound: [Float]) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count))!
        buffer.frameLength = buffer.frameCapacity
        for (i, sample) in sound.enumerated() {
            buffer.int16ChannelData![0][i] = Int16(max(-1, min(1, sample)) * Float(Int16.max))
        }
        return buffer
    }
}
