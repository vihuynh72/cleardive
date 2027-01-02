import DiveCore
import FluidAudio
import Foundation

/// A sentence as two recognizers heard it. Either can be wrong, in different places.
struct Heard: Equatable, Sendable {
    var text: String
    var other: String
    /// Whether "Clear Dive" came before it while the person dictates, so that it is no text.
    var isCall = false

    /// The other version, when it says something else.
    var second: String? { other.isEmpty || SentenceReader.areSame(text, other) ? nil : other }
}

/// Turns sound at 16 kHz into words.
protocol Hearing: Sendable {
    /// Whether the models are on this Mac, so that `load` takes half a second and no internet.
    func areThere(in folder: URL) -> Bool
    /// Loads the models into memory; the first time ever it downloads them into the folder. `progress` goes from 0 to 1
    /// and counts only the download.
    func load(from folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws
    /// Loads only what `glance` needs. That takes 23 MB, so it can stay for somebody who waits for one phrase.
    func loadGlance(from folder: URL) async throws
    /// The words so far, fast enough to be asked several times a second.
    func glance(_ sound: [Float]) async throws -> String
    /// The whole sentence. As text it comes without "um" and without words that were said twice, and has no other version.
    func read(_ sound: [Float], asText: Bool) async throws -> Heard
    /// Gives the memory back until the next `load`, all of it or all that `glance` does not need.
    func rest(keepsGlance: Bool) async
}

/// Two models that run on this Mac. Parakeet Ultra needs 50 ms and understands a word before it is over. Cohere
/// Transcribe 2 Nano needs twice as long and makes fewer mistakes with accents. Where Downstroke has the large model in
/// memory, that one reads instead of Nano, because it makes fewer still.
actor Ears: Hearing {
    private let ultra = AsrManager(config: .default)
    private let nano = CoherePipeline(), large = LargeEars()
    private var nanoModels: CoherePipeline.LoadedModels?
    private var lastWake = ContinuousClock.now - .seconds(60)
    /// Nil as long as Ultra is not loaded.
    private var layers: Int?
    /// Ultra takes no more than this at a time.
    private static let longest = 15 * SpeechTurns.sampleRate

    /// Written once everything has been downloaded and has worked.
    private static let mark = "cohere-2-nano and parakeet-ultra are complete"

    nonisolated func areThere(in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: Self.mark).path)
    }

    func load(from folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        // Something can be missing or broken all the same. Then it is fetched again.
        if areThere(in: folder), (try? await open(in: folder)) != nil { return }
        try await ModelHub.download(.cohereTranscribe2NanoCoreml, to: folder, variant: "base") {
            progress($0.fractionCompleted * 0.45)
        }
        _ = try await AsrModels.download(to: folder.appending(path: Repo.parakeetUltra.folderName), version: .ultra) {
            progress(0.45 + $0.fractionCompleted * 0.5)
        }
        try await open(in: folder)
        try Data().write(to: folder.appending(path: Self.mark))
    }

    private func open(in folder: URL) async throws {
        let nanoFolder = folder.appending(path: Repo.cohereTranscribe2NanoCoreml.folderName)
        async let nanoModels = CoherePipeline.loadModels(
            encoderDir: nanoFolder, decoderDir: nanoFolder, vocabDir: nanoFolder,
            model: .transcribe2Nano, wordTimestamps: false)
        try await loadGlance(from: folder)
        self.nanoModels = try await nanoModels
    }

    func loadGlance(from folder: URL) async throws {
        guard layers == nil else { return }
        try await ultra.loadModels(AsrModels.load(from: folder.appending(path: Repo.parakeetUltra.folderName), version: .ultra))
        layers = await ultra.decoderLayerCount
    }

    func glance(_ sound: [Float]) async throws -> String {
        guard let layers else { throw CancellationError() }
        // Somebody has begun to speak. Whoever only waits for its name has not loaded Nano.
        if nanoModels != nil, lastWake.duration(to: .now) > .seconds(20) {
            lastWake = .now
            large.getReady()
        }
        var state = TdtDecoderState.make(decoderLayers: layers)
        return try await ultra.transcribe(Array(sound.suffix(Self.longest)), decoderState: &state, language: .english).text
    }

    func read(_ sound: [Float], asText: Bool) async throws -> Heard {
        guard let nanoModels else { throw CancellationError() }
        // Both at once take hardly longer than the slower one. The end of a long sentence would be no second version of it.
        async let other = asText || sound.count > Self.longest ? "" : glance(sound)
        let text = try await large.read(sound) { [nano] in
            try await nano.transcribeLong(audio: sound, models: nanoModels, language: .english, transcriptMode: asText ? .clean : .verbatim).text
        }
        let both = try await Heard(text: text, other: other)
        return both.text.isEmpty ? Heard(text: both.other, other: "") : both
    }

    func rest(keepsGlance: Bool) async {
        nanoModels = nil
        guard !keepsGlance else { return }
        layers = nil
        await ultra.cleanup()
    }
}
