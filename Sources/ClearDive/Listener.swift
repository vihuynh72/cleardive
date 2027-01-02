import AVFoundation
import DiveCore
import os

enum ListenerEvent: Equatable, Sendable {
    /// The models are being downloaded, from 0 to 1.
    case loading(Double)
    /// Somebody has said "Clear Dive". What they want can follow in the same breath.
    case woken
    /// The microphone is open, and speech is heard from now on.
    case open
    /// The words so far in a sentence that is not over. After `goesOn` only the new ones.
    case hearing(String)
    /// A finished sentence, and how it sounded at 16 kHz. When the person went on after all, it comes once more as a whole.
    case said(Heard, [Float], isMore: Bool)
    /// The person goes on right after a sentence that seemed to be over, so there is more to come.
    case goesOn
    /// The sentence that was being said goes on in another app, so it does not come.
    case dropped
    /// Nobody has spoken for 30 seconds.
    case quiet
    /// Why it stopped or could not start, in words for the person.
    case failed(String)
}

/// Something that delivers sound, as `Microphone` does.
protocol SoundSource: Sendable {
    func start()
    func stop()
    /// Sends the sound in larger pieces while nobody waits for an answer, because every piece costs power.
    func calm(_ isCalm: Bool)
}

extension SoundSource {
    func calm(_ isCalm: Bool) {}
}

/// Turns what the microphone hears into text, on this Mac.
actor Listener {
    /// What it works with. Tests bring their own.
    struct Parts: Sendable {
        var ears: any Hearing = Ears()
        /// Nil for the model that comes with the app.
        var judge: (@Sendable ([Float]) -> Float)?
        var models = URL.applicationSupportDirectory.appending(path: "Clear Dive/models")
        var mayListen: @Sendable () async -> Bool = { await AVCaptureDevice.requestAccess(for: .audio) }
        var source: @Sendable (_ onAudio: @escaping @Sendable ([Float], Double) -> Void,
                               _ onFailure: @escaping @Sendable (String) -> Void) -> any SoundSource = {
            Microphone(onAudio: $0, onFailure: $1)
        }
    }

    /// Whether the person wants to call it with "Clear Dive".
    static let setting = "listensForClearDive"
    /// How many seconds without a word it waits for the next one, and 0 for ever.
    static let length = "listensFor"
    static func patience(in defaults: UserDefaults = .standard) -> Int? {
        let seconds = defaults.object(forKey: length) as? Int ?? 300
        return seconds == 0 ? nil : seconds
    }

    /// Everything that happens, in order, for one reader.
    nonisolated let events: AsyncStream<ListenerEvent>
    /// How loud it is, a few hundredths of a second after it was heard and long before the words are known.
    nonisolated let meter = VoiceMeter()

    /// While the app itself speaks, it hears nothing but `hearsStop`, or it would take its own words for a request.
    nonisolated let isDeaf = OSAllocatedUnfairLock(initialState: false)
    /// What it does hear then: how much in all, and the end of it. Nil while nobody wants to know.
    private nonisolated let overheard = OSAllocatedUnfairLock<(count: Int, sound: [Float])?>(initialState: nil)
    /// While the person talks to another app, nothing of that is heard here, and no time goes by.
    nonisolated let isElsewhere = OSAllocatedUnfairLock(initialState: false)
    /// That is an app to dictate into, and how it says that it listens: with "begin" and "end".
    static let dictation = "dev.vihuynh72.dictation", elsewhere = Notification.Name("\(dictation).listening")
    /// While the person dictates, what they say is text, unless it begins with "Clear Dive".
    nonisolated let isDictating = OSAllocatedUnfairLock(initialState: false)

    private let report: AsyncStream<ListenerEvent>.Continuation
    private let parts: Parts
    private var judge: (@Sendable ([Float]) -> Float)?
    /// Asked at a pause, with the sentence so far and its sound, whether that was all. If not, the person gets more time.
    /// `isMore` is for one that the person has gone on with after it seemed to be over.
    private let isOver: @MainActor @Sendable (Heard, [Float], _ isMore: Bool) async -> Bool
    /// Whether what was said last can still be changed. Once it is done, whoever speaks begins a new sentence.
    private let isUnderway: @MainActor @Sendable () -> Bool
    private var loading: Task<Bool, Never>?
    private var microphone: (any SoundSource)?
    private var listening: Task<Void, Never>?
    private var wanted = false
    /// Whether it only waits for "Clear Dive". What it hears until then is gone after two seconds.
    private var isAsleep = false
    /// Whether somebody who goes on at once is taken to go on with the same sentence.
    private var joins = true
    /// Counts the sessions, so that a late failure of an earlier microphone does not close the one in use.
    private var session = 0

    init(parts: Parts = Parts(), isUnderway: @escaping @MainActor @Sendable () -> Bool = { true },
         isOver: @escaping @MainActor @Sendable (Heard, [Float], _ isMore: Bool) async -> Bool) {
        self.parts = parts
        self.isUnderway = isUnderway
        self.isOver = isOver
        (events, report) = AsyncStream.makeStream()
    }

    /// Loads the models once; the first time ever it downloads them. True when they are ready.
    @discardableResult
    func load() async -> Bool {
        let task = loading ?? Task { await loadModels() }
        loading = task
        let isLoaded = await task.value
        if !isLoaded { loading = nil }
        return isLoaded
    }

    /// Opens the microphone, after asking for permission if needed. What is said while the models are still loading waits
    /// for them. `joins` is whether somebody who goes on at once is taken to go on with the same sentence.
    func start(joins: Bool = true) async { await open(joins: joins, asleep: false) }

    /// Waits for "Clear Dive" with the microphone open, and drops an unfinished sentence.
    func doze() async {
        // The models are only downloaded for somebody who wants to speak.
        guard parts.ears.areThere(in: parts.models) else { return stop() }
        await open(joins: true, asleep: true)
    }

    private func open(joins: Bool, asleep: Bool) async {
        wanted = true
        (self.joins, isAsleep) = (joins, asleep)
        // The first time ever they have to be downloaded, and that takes minutes.
        if !parts.ears.areThere(in: parts.models) { guard await load(), wanted else { return } }
        guard await parts.mayListen() else {
            report.yield(.failed("Clear Dive may not use the microphone. Allow it in System Settings, under Privacy & Security."))
            return
        }
        // When it is on already, it only listens in another way from now on.
        microphone?.calm(asleep)
        // A session that was stopped has to be over first.
        if microphone == nil { await listening?.value }
        guard wanted, microphone == nil else { return }

        session += 1
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let converter = SpeechConverter()
        let microphone = parts.source(
            { [meter, isDeaf, isElsewhere, overheard] sound, rate in
                var samples = converter.convert(sound, from: rate)
                let silence = [Float](repeating: 0, count: samples.count), isForOthers = isElsewhere.withLock { $0 }
                if isForOthers { samples = silence }
                if isDeaf.withLock({ $0 }) {
                    overheard.withLock { [samples] in $0 = $0.map { ($0.count + samples.count, ($0.sound + samples).suffix(Self.memory)) } }
                    samples = silence
                }
                meter.hear(samples, at: Date.timeIntervalSinceReferenceDate)
                // An empty piece stands for whatever is said to others.
                if isForOthers { feed.yield([]) } else if !samples.isEmpty { feed.yield(samples) }
            },
            { [session] reason in Task { await self.fail(reason, in: session) } })
        self.microphone = microphone
        listening = Task(priority: .userInitiated) { [session] in
            await listen(to: audio, in: session, joins: self.joins, asleep: isAsleep) { await self.load() }
        }
        microphone.calm(asleep)
        microphone.start()
    }

    /// Waits until somebody says "stop" while the app says this text, which sounds like `own` and begins now. False when nobody did
    /// before it was cancelled.
    func hearsStop(during text: String, own: [Float]) async -> Bool {
        overheard.withLock { $0 = (0, []) }
        defer { overheard.withLock { $0 = nil } }
        var seen = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
            guard let (count, sound) = overheard.withLock({ $0 }), count - seen >= Self.drowsy else { continue }
            seen = count
            let person = OwnVoice.removed(from: sound, own: own, at: count - sound.count)
            guard let words = try? await parts.ears.glance(person) else { return false }
            if OwnVoice.isStop(words, during: text) { return !Task.isCancelled }
        }
        return false
    }

    /// Closes the microphone and drops an unfinished sentence.
    func stop() {
        wanted = false
        microphone?.stop()
        microphone = nil
        listening?.cancel()
    }

    private func fail(_ reason: String, in failed: Int) {
        guard failed == session, microphone != nil else { return }
        stop()
        report.yield(.failed(reason))
    }

    /// Gives the memory of the models back. They come back with the next `start`, which takes a third of a second.
    func rest() async {
        guard !wanted || isAsleep, loading != nil else { return }
        loading = nil
        await parts.ears.rest(keepsGlance: isAsleep)
    }

    private func loadModels() async -> Bool {
        do {
            let reported = OSAllocatedUnfairLock(initialState: 0)
            try await parts.ears.load(from: parts.models) { [report] progress in
                let percent = min(Int(progress * 100), 99)
                reported.withLock { last in
                    guard percent > last else { return }
                    last = percent
                    report.yield(.loading(Double(percent) / 100))
                }
            }
            judge = try judge ?? parts.judge ?? TurnJudge().sure
            if reported.withLock({ $0 }) > 0 { report.yield(.loading(1)) }
            // What earlier versions of the app used.
            try? FileManager.default.removeItem(at: parts.models.appending(path: "parakeet-unified-en-0.6b"))
            return true
        } catch {
            report.yield(.failed("The speech models could not be loaded. \(error.localizedDescription)"))
            return false
        }
    }

    // MARK: - Sentences

    private struct Sentence {
        var sound: [Float] = []
        /// Where the new part of the sound begins, when the part before it was already taken for a whole sentence.
        var start = 0
        /// How much of the sound was glanced at, and how much the judge has heard.
        var glanced = 0, judged = 0
        var text = ""
        /// The sentence up to the pause that the person makes just now.
        var heard: Heard?
        /// Whether it is known to be complete at this pause.
        var isComplete = false
        /// How much of the sound was there when it turned out to hold "Clear Dive". 0 without that.
        var woken = 0
        /// Whether somebody has called the app with it, or just before it.
        var isCall = false
    }

    /// Whoever goes on so soon has not finished before, however much it sounded like it. That is true for four in five
    /// of those who were cut off.
    private static let stillTheSame = SpeechTurns.sampleRate * 12 / 10

    /// Whoever speaks has said a word by then. Before that it was a chair or a fan, which is no part of a sentence.
    private static let longestNoise = SpeechTurns.sampleRate * 12 / 10

    private static let longestText = SpeechTurns.sampleRate * 20

    /// The moment before a voice is taken for one belongs to the first word.
    private static let leadIn = SpeechTurns.sampleRate * 36 / 100
    /// How often it glances at the words while somebody speaks.
    private static let glance = SpeechTurns.sampleRate * 16 / 100
    /// Each time it goes through the whole sentence, so after this much it looks half as often. Hardly any command is that long.
    private static let longCommand = SpeechTurns.sampleRate * 4
    /// The same while it is asleep, and how much it remembers then. The phrase takes less than a second.
    private static let drowsy = SpeechTurns.sampleRate * 40 / 100, memory = SpeechTurns.sampleRate * 24 / 10

    /// `ready` returns once the models are there, or false when they cannot be had.
    func listen(to audio: AsyncStream<[Float]>, in session: Int, joins: Bool = true, asleep: Bool = false,
                ready: () async -> Bool = { true }) async {
        (self.joins, isAsleep) = (joins, asleep)
        var turns = SpeechTurns(), sentence = Sentence(), recent: [Float] = [], isOpen = false
        /// What it remembers while it is asleep, and how much of that it has not looked at.
        var dream: [Float] = [], unseen = 0
        /// The last sentence, unless it was complete, and how much was heard since.
        var last: (sound: [Float], age: Int, woken: Int, isCall: Bool)?
        do {
            for await samples in audio {
                guard !samples.isEmpty else {
                    // After a pause it was all that was meant for this app. Otherwise the rest of it goes to the other one.
                    if let heard = sentence.heard, !heard.text.isEmpty {
                        report.yield(.said(heard, sentence.sound, isMore: sentence.start > 0))
                    } else if !sentence.text.isEmpty {
                        report.yield(.dropped)
                    }
                    (sentence, last, recent, dream, unseen) = (Sentence(), nil, [], [], 0)
                    _ = turns.end()
                    continue
                }
                if isAsleep {
                    (isOpen, last, recent, sentence) = (false, nil, [], Sentence())
                    dream = (dream + samples).suffix(Self.memory)
                    unseen += samples.count
                    _ = turns.hear(samples)
                    // It looks only while somebody speaks, or has just finished.
                    guard turns.silence < 0.5, unseen >= Self.drowsy else { continue }
                    unseen = 0
                    try await parts.ears.loadGlance(from: parts.models)
                    guard let rest = try await WakePhrase.rest(of: parts.ears.glance(dream)), isAsleep else { continue }
                    isAsleep = false
                    microphone?.calm(false)
                    sentence = Sentence(sound: dream, glanced: dream.count, text: rest, woken: dream.count)
                    dream = []
                    turns.wake()
                    turns.read(rest)
                    report.yield(.woken)
                    isOpen = true
                    guard await ready() else { return }
                    if !rest.isEmpty { report.yield(.hearing(rest)) }
                    continue
                }
                if !isOpen {
                    // Whatever went on while it was asleep.
                    (dream, unseen) = ([], 0)
                    _ = turns.end()
                    turns.wake()
                    // Only the first sound proves that the microphone works.
                    report.yield(.open)
                    isOpen = true
                    guard await ready() else { return }
                }
                recent = (recent + samples).suffix(Self.leadIn)
                last?.age += samples.count
                switch turns.hear(samples) {
                case .waiting:
                    break
                case .quiet:
                    sentence = Sentence()
                    report.yield(.quiet)
                case .speaking:
                    if sentence.sound.isEmpty, let last, last.age < Self.stillTheSame, await isUnderway() {
                        (sentence.sound, sentence.start, sentence.woken, sentence.isCall) = (last.sound + recent, last.sound.count, last.woken, last.isCall)
                    } else {
                        sentence.sound += sentence.sound.isEmpty ? recent : samples
                    }
                    if sentence.text.isEmpty, sentence.heard == nil, sentence.sound.count - max(sentence.start, sentence.woken) >= Self.longestNoise {
                        sentence = Sentence(sound: recent, isCall: sentence.isCall)
                    }
                    try await follow(&sentence, &turns)
                    guard !Task.isCancelled else { return }
                    guard try await isFinished(&sentence, turns) else { break }
                    guard !Task.isCancelled else { return }
                    if let heard = sentence.heard, !heard.text.isEmpty {
                        report.yield(.said(heard, sentence.sound, isMore: sentence.start > 0))
                        // In a text one sentence follows the other, so only one that does not sound finished goes on.
                        let isWhole = sentence.isComplete || isDictating.withLock { $0 } && (judge?(sentence.sound) ?? 0) >= 0.5
                        last = self.joins && !isWhole ? (sentence.sound, 0, sentence.woken, heard.isCall) : nil
                    }
                    recent = recent.suffix(turns.end())
                    // After no more than "Clear Dive" the next sentence is what they want.
                    sentence = Sentence(isCall: sentence.heard.map { $0.isCall && $0.text.isEmpty } ?? false)
                }
            }
        } catch is CancellationError {
        } catch {
            fail("Speech recognition stopped. \(error.localizedDescription)", in: session)
        }
    }

    /// Glances at the words while the voice is there, and reads the whole sentence once at each pause.
    private func follow(_ sentence: inout Sentence, _ turns: inout SpeechTurns) async throws {
        if turns.silence < 0.3 {
            // The voice is back, so what was read is not all.
            if turns.sameWords < 1 { (sentence.heard, sentence.isComplete) = (nil, false) }
            let new = sentence.sound[sentence.start...]
            let isLong = new.count - sentence.woken >= Self.longCommand
            guard new.count >= Self.leadIn, sentence.sound.count - sentence.glanced >= Self.glance * (isLong ? 2 : 1) else { return }
            sentence.glanced = sentence.sound.count
            // Only the first part of a sentence has the phrase in it.
            let seen = try await asked(Heard(text: parts.ears.glance(Array(new)), other: ""), isWoken: sentence.woken > 0 && sentence.start == 0)
            // A call is a sentence of its own, however soon it follows a dictated one.
            if seen.isCall, sentence.start > 0 { sentence = Sentence(sound: Array(new), glanced: new.count) }
            let text = seen.text
            guard !text.isEmpty, text != sentence.text, !Task.isCancelled else { return }
            if sentence.start > 0, sentence.text.isEmpty { report.yield(.goesOn) }
            (sentence.text, sentence.heard, sentence.isComplete) = (text, nil, false)
            turns.read(text)
            report.yield(.hearing(text))
        }
        // In a loud room it never gets silent, but a second without a new word means the same.
        if sentence.heard == nil, turns.silence >= 0.3 || turns.sameWords >= 1 {
            let isNoise = sentence.start > 0 && sentence.text.isEmpty
            let heard = isNoise ? Heard(text: "", other: "") : try await read(sentence)
            sentence.heard = heard
            guard !heard.text.isEmpty, !Task.isCancelled else { return }
            turns.read(sentence.text.isEmpty ? heard.text : sentence.text)
            sentence.isComplete = await isOver(heard, sentence.sound, sentence.start > 0)
            // Whoever dictates can go on for minutes, and all of a sentence is read again at every pause.
            if sentence.sound.count >= Self.longestText, isDictating.withLock({ $0 }) { sentence.isComplete = true }
        }
    }

    /// Whether the person has finished, or only stops to think.
    private func isFinished(_ sentence: inout Sentence, _ turns: SpeechTurns) async throws -> Bool {
        // The judge takes a few milliseconds, so it is asked 25 times a second and not with every sound.
        guard sentence.isComplete || sentence.sound.count - sentence.judged >= SpeechTurns.sampleRate / 25 else { return false }
        sentence.judged = sentence.sound.count
        // Nothing but a noise.
        if let heard = sentence.heard, heard.text.isEmpty, turns.silence >= 0.3 { return true }
        let text = sentence.heard?.text ?? sentence.text
        guard TurnEnd.isOver(silence: turns.silence, sameWords: turns.sameWords, sinceWord: turns.sinceWord, text: text,
                             isCommand: sentence.isComplete,
                             sure: { judge?(sentence.sound) ?? 0 }) else { return false }
        if sentence.heard == nil { sentence.heard = try await read(sentence) }
        return true
    }

    private func read(_ sentence: Sentence) async throws -> Heard {
        var heard = try await asked(parts.ears.read(sentence.sound, asText: isDictating.withLock { $0 }), isWoken: sentence.woken > 0)
        heard.isCall = heard.isCall || sentence.isCall
        return heard
    }

    /// Without the phrase that somebody has called the app with. After `isWoken` it is in there somewhere.
    private func asked(_ heard: Heard, isWoken: Bool) -> Heard {
        if isDictating.withLock({ $0 }) { return WakePhrase.call(in: heard.text).map { Heard(text: $0, other: "", isCall: true) } ?? heard }
        guard isWoken else { return Heard(text: WakePhrase.without(heard.text), other: WakePhrase.without(heard.other)) }
        let one = WakePhrase.rest(of: heard.text), two = WakePhrase.rest(of: heard.other)
        // Whoever has not understood the phrase does not know where the request begins.
        return Heard(text: one ?? two ?? "", other: two ?? "")
    }
}

/// Changes sound from any sample rate to the 16 kHz the recognizer needs.
/// It keeps its converter between calls, so there is no click where two pieces meet.
/// Only the thread that delivers the audio calls `convert`.
final class SpeechConverter: @unchecked Sendable {
    private static let format = AVAudioFormat(standardFormatWithSampleRate: Double(SpeechTurns.sampleRate), channels: 1)!
    private var converter: AVAudioConverter?

    func convert(_ samples: [Float], from rate: Double) -> [Float] {
        guard let from = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return [] }
        if converter?.inputFormat != from { converter = AVAudioConverter(from: from, to: Self.format) }
        let capacity = AVAudioFrameCount(Double(samples.count) * Self.format.sampleRate / rate) + 256
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { return [] }
        var used = 0
        // It loses a part of what it gets beyond what it asks for.
        converter.convert(to: output, error: nil) { wanted, status in
            let next = Array(samples.dropFirst(used).prefix(Int(wanted)))
            used += next.count
            status.pointee = next.isEmpty ? .noDataNow : .haveData
            return next.isEmpty ? nil : Self.buffer(of: next, in: from)
        }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }

    /// Saves samples at 16 kHz as a sound file. Nothing for no samples.
    static func write(_ samples: [Float], to url: URL) throws {
        guard !samples.isEmpty else { return }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SpeechTurns.sampleRate,
                                       AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16]
        try AVAudioFile(forWriting: url, settings: settings).write(from: buffer(of: samples))
    }

    static func buffer(of samples: [Float], in format: AVAudioFormat = format) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        return buffer
    }
}
