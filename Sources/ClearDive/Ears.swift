import DiveCore
import FluidAudio
import Foundation

/// A sentence as two recognizers heard it. Either can be wrong, in different places.
struct Heard: Equatable, Sendable {
    var text: String
    var other: String

    /// The other version, when it says something else.
    var second: String? { other.isEmpty || SentenceReader.areSame(text, other) ? nil : other }
}

/// Turns sound at 16 kHz into words.
protocol Hearing: Sendable {
    /// Loads the models into memory; the first time ever it downloads them into the folder. `progress` goes from 0 to 1.
    func load(from folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws
    /// The words so far, fast enough to be asked several times a second.
    func glance(_ sound: [Float]) async throws -> String
    /// The whole sentence.
    func read(_ sound: [Float]) async throws -> Heard
    /// Gives the memory back until the next `load`.
    func rest() async
}

/// Two models that run on this Mac. Parakeet Ultra needs 50 ms and understands a word before it is over. Cohere
/// Transcribe 2 Nano needs twice as long and makes fewer mistakes with accents.
actor Ears: Hearing {
    private let ultra = AsrManager(config: .default)
    private let nano = CoherePipeline()
    private var nanoModels: CoherePipeline.LoadedModels?
    private var layers = 0
    /// Ultra takes no more than this at a time.
    private static let longest = 15 * SpeechTurns.sampleRate

    func load(from folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await ModelHub.download(.cohereTranscribe2NanoCoreml, to: folder, variant: "base") {
            progress($0.fractionCompleted * 0.45)
        }
        let nanoFolder = folder.appending(path: Repo.cohereTranscribe2NanoCoreml.folderName)
        async let nanoModels = CoherePipeline.loadModels(
            encoderDir: nanoFolder, decoderDir: nanoFolder, vocabDir: nanoFolder,
            model: .transcribe2Nano, wordTimestamps: false)
        let ultraFolder = folder.appending(path: Repo.parakeetUltra.folderName)
        try await ultra.loadModels(AsrModels.downloadAndLoad(to: ultraFolder, version: .ultra) {
            // The second half of what it counts is the loading.
            progress(0.45 + min($0.fractionCompleted, 0.5))
        })
        layers = await ultra.decoderLayerCount
        self.nanoModels = try await nanoModels
    }

    func glance(_ sound: [Float]) async throws -> String {
        var state = TdtDecoderState.make(decoderLayers: layers)
        return try await ultra.transcribe(Array(sound.suffix(Self.longest)), decoderState: &state, language: .english).text
    }

    func read(_ sound: [Float]) async throws -> Heard {
        guard let nanoModels else { throw CancellationError() }
        // Both at once take hardly longer than the slower one. The end of a long sentence would be no second version of it.
        async let other = sound.count > Self.longest ? "" : glance(sound)
        let text = try await nano.transcribeLong(audio: sound, models: nanoModels, language: .english, transcriptMode: .verbatim).text
        let both = try await Heard(text: text, other: other)
        return both.text.isEmpty ? Heard(text: both.other, other: "") : both
    }

    func rest() async {
        nanoModels = nil
        await ultra.cleanup()
    }
}
