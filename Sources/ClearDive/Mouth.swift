import AVFoundation
import FluidAudio
import NaturalLanguage
import Synchronization

/// Says something aloud.
@MainActor
protocol Speaking: AnyObject {
    /// Whether the voice has been downloaded.
    var isThere: Bool { get }
    /// Downloads the voice, when that was never done.
    func fetch()
    /// Loads the voice, so that the first answer does not wait for it.
    func getReady()
    /// Returns when it was said, or when somebody hushed it. Without the voice it says nothing. `began` gets the sound at 16 kHz in the
    /// moment in which it begins.
    func say(_ text: String, began: ([Float]) -> Void) async
    func hush()
    /// Gives the memory back.
    func rest()
}

/// The voice of the app, which runs on this Mac. The voices that macOS lends to apps sound like a machine.
@MainActor
final class Mouth: Speaking {
    static let own = Mouth()
    /// Whether the person wants to hear answers when they have called from afar.
    static let setting = "answersAloud"
    static var isWanted: Bool { UserDefaults.standard.object(forKey: setting) as? Bool ?? true }
    private static let voice = "af_heart"

    private let folder: URL
    private var loading: Task<KokoroAneManager, Error>?
    private var player: AVAudioPlayer?
    /// How often it was told to be quiet.
    private var hushes = 0

    init(folder: URL = .applicationSupportDirectory.appending(path: "Clear Dive/models")) { self.folder = folder }

    /// Written once everything has been downloaded and has worked.
    private var mark: URL { folder.appending(path: "kokoro is complete") }
    var isThere: Bool { FileManager.default.fileExists(atPath: mark.path) }

    func fetch() {
        guard !isThere, loading == nil else { return }
        load()
        Task { [mark] in
            if (try? await loading?.value) != nil { try? Data().write(to: mark) }
            rest()
        }
    }

    func getReady() { if isThere { load() } }

    private func load() {
        guard loading == nil else { return }
        loading = Task { [folder] in
            // The other form of it takes four times the room, for a few hundredths of a second.
            let kokoro = KokoroAneManager(directory: folder, version: .v3, foldedGenerator: false)
            try await kokoro.initialize(preloadVoices: [Self.voice])
            return kokoro
        }
    }

    func say(_ text: String, began: ([Float]) -> Void) async {
        let before = hushes, lent = LentVoice.voice(for: text)
        guard let (samples, rate) = if let lent { await LentVoice().sound(of: text, lent) } else { await sound(of: text) }, before == hushes,
              let player = try? AVAudioPlayer(data: AudioWAV.data(from: samples, sampleRate: rate, normalize: false)) else { return }
        self.player = player
        let own = SpeechConverter().convert(samples, from: rate)
        player.play()
        began(own)
        while player.isPlaying, player === self.player, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
    }

    private func sound(of text: String) async -> (samples: [Float], rate: Double)? {
        getReady()
        // An answer that comes once the voice is downloaded comes a minute late.
        guard isThere, let mine = loading else { return nil }
        guard let kokoro = try? await mine.value else {
            // Something is missing after all, so it is fetched again.
            try? FileManager.default.removeItem(at: mark)
            if mine == loading { loading = nil }
            return nil
        }
        guard let spoken = try? await kokoro.synthesizeDetailed(text: text, voice: Self.voice), mine == loading else { return nil }
        return (spoken.samples, Double(spoken.sampleRate))
    }

    func hush() {
        // Also what is still being made.
        hushes += 1
        player?.stop()
        player = nil
    }

    func rest() { loading = nil }
}

/// A voice of macOS, for a text in another language. The own one knows English and nothing else.
@MainActor
final class LentVoice: NSObject, AVSpeechSynthesizerDelegate {
    private let speaker = AVSpeechSynthesizer()
    private var end: CheckedContinuation<Void, Never>?

    /// Nil for English, for what could be anything, and for a language that this Mac has no voice for.
    static func voice(for text: String) -> AVSpeechSynthesisVoice? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let (language, sure) = recognizer.languageHypotheses(withMaximum: 1).first, language != .english, sure > 0.9 else { return nil }
        return AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix(language.rawValue) }.flatMap { AVSpeechSynthesisVoice(language: $0.language) }
    }

    func sound(of text: String, _ voice: AVSpeechSynthesisVoice) async -> (samples: [Float], rate: Double)? {
        final class Heard: Sendable { let sound = Mutex<(samples: [Float], rate: Double)>(([], 0)) }
        let words = AVSpeechUtterance(string: text), heard = Heard()
        words.voice = voice
        speaker.delegate = self
        await withCheckedContinuation {
            end = $0
            speaker.write(words) { piece in
                guard let piece = piece as? AVAudioPCMBuffer, let sound = piece.floatChannelData?[0] else { return }
                heard.sound.withLock {
                    $0.samples.append(contentsOf: UnsafeBufferPointer(start: sound, count: Int(piece.frameLength)))
                    $0.rate = piece.format.sampleRate
                }
            }
        }
        return heard.sound.withLock { $0.samples.isEmpty ? nil : $0 }
    }

    nonisolated func speechSynthesizer(_ speaker: AVSpeechSynthesizer, didFinish words: AVSpeechUtterance) { Task { @MainActor in over() } }
    nonisolated func speechSynthesizer(_ speaker: AVSpeechSynthesizer, didCancel words: AVSpeechUtterance) { Task { @MainActor in over() } }

    private func over() {
        end?.resume()
        end = nil
    }
}
