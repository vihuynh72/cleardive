import AVFoundation
import FluidAudio

/// Says something aloud.
@MainActor
protocol Speaking: AnyObject {
    /// Downloads the voice, when that was never done.
    func fetch()
    /// Loads the voice, so that the first answer does not wait for it.
    func getReady()
    /// Returns when it was said, or when somebody hushed it. Without the voice it says nothing.
    func say(_ text: String) async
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
    private var isThere: Bool { FileManager.default.fileExists(atPath: mark.path) }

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

    func say(_ text: String) async {
        let before = hushes
        getReady()
        // An answer that comes once the voice is downloaded comes a minute late.
        guard isThere, let mine = loading else { return }
        guard let kokoro = try? await mine.value else {
            // Something is missing after all, so it is fetched again.
            try? FileManager.default.removeItem(at: mark)
            if mine == loading { loading = nil }
            return
        }
        guard let sound = try? await kokoro.synthesize(text: text, voice: Self.voice), mine == loading, before == hushes,
              let player = try? AVAudioPlayer(data: sound) else { return }
        self.player = player
        player.play()
        while player.isPlaying, player === self.player, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
    }

    func hush() {
        // Also what is still being made.
        hushes += 1
        player?.stop()
        player = nil
    }

    func rest() { loading = nil }
}
