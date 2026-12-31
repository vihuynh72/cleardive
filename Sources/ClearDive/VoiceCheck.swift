import AVFoundation
import DiveCore
import Synchronization

/// Shows one command after another to read aloud, and keeps what was heard of each, with its recording.
@MainActor
final class VoiceCheck {
    struct Result: Codable {
        let say, heard: String
        /// What the second recognizer heard.
        let again: String?
        let isRight: Bool
    }

    /// What the microphone hears while one command is on show.
    final class Tape: Sendable {
        private let samples = Mutex<[Float]>([])
        func add(_ new: [Float]) { samples.withLock { $0 += new } }
        func cut() -> [Float] { samples.withLock { let all = $0; $0 = []; return all } }
    }

    nonisolated let tape = Tape()
    private let apps: Apps
    private let commands: [(say: String, means: Command)]
    private let folder: URL
    private var results: [Result] = []

    init(apps: Apps, folder: URL = .applicationSupportDirectory.appending(path: "Clear Dive/voice")) throws {
        self.apps = apps
        // An app that is not on this Mac cannot be opened, however well its name is heard.
        commands = ReadAloud.commands.filter { if case .open(let app) = $0.means { apps.has(app) } else { true } }
        let time = DateFormatter()
        time.dateFormat = "yyyy-MM-dd HH.mm"
        self.folder = folder.appending(path: time.string(from: .now))
        try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
    }

    /// The command to read now. After the last one it is the score.
    func state(heard: String = "") -> NotchState {
        guard !isOver else {
            return .did("\(results.count(where: \.isRight)) of \(results.count) understood")
        }
        return .reading(say: commands[results.count].say, heard: heard, progress: "\(results.count + 1) of \(commands.count)")
    }

    var isOver: Bool { results.count == commands.count }

    /// Takes a finished sentence and what it was taken for, and moves on to the next one. True when that was right.
    func hear(_ sentence: String, again: String?, command: Command?) throws -> Bool {
        let (say, means) = commands[results.count]
        let isRight = isSame(command, means)
        results.append(Result(say: say, heard: sentence, again: again, isRight: isRight))
        let name = String(format: "%02d %@.wav", results.count, say)
        try write(tape.cut(), to: folder.appending(path: name))
        // After every command, so that a check given up half way still counts.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        try encoder.encode(results).write(to: folder.appending(path: "results.json"))
        return isRight
    }

    private func isSame(_ heard: Command?, _ wanted: Command) -> Bool {
        if case .open(let a)? = heard, case .open(let b) = wanted { return apps.fullName(of: a) == apps.fullName(of: b) }
        return heard == wanted
    }

    private func write(_ samples: [Float], to url: URL) throws {
        guard !samples.isEmpty else { return }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SpeechTurns.sampleRate,
                                       AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16]
        try AVAudioFile(forWriting: url, settings: settings).write(from: SpeechConverter.buffer(of: samples))
    }
}
