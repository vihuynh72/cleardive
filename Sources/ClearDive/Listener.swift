import AVFoundation
import DiveCore
import FluidAudio
import os

enum ListenerEvent: Equatable, Sendable {
    /// The models are being downloaded and loaded, from 0 to 1.
    case loading(Double)
    /// The microphone is open, and speech is heard from now on.
    case open
    /// The words so far in a sentence that is not over.
    case hearing(String)
    /// A finished sentence, and how it sounded at 16 kHz.
    case said(String, [Float])
    /// Nobody has spoken for 30 seconds.
    case quiet
    /// Why it stopped or could not start, in words for the person.
    case failed(String)
}

/// Turns what the microphone hears into text, on this Mac.
actor Listener {
    /// Everything that happens, in order, for one reader.
    nonisolated let events: AsyncStream<ListenerEvent>

    private let report: AsyncStream<ListenerEvent>.Continuation
    // This encoder decodes 160 ms at a time and looks 160 ms ahead. Greedy decoding shows
    // each word at once; beam search holds words back until the sentence is nearly over.
    private let recognizer = StreamingUnifiedAsrManager(
        config: UnifiedConfig(leftFrames: 70, chunkFrames: 2, rightFrames: 2), decoding: .greedy)
    private var loading: Task<Bool, Never>?
    private var microphone: Microphone?
    private var listening: Task<Void, Never>?
    private var wanted = false
    /// Counts the sessions, so that a late failure of an earlier microphone does not close the one in use.
    private var session = 0

    init() {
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

    /// Opens the microphone, after loading the models and asking for permission if needed.
    /// `tape` gets everything it hears, as samples at 16 kHz.
    func start(tape: (@Sendable ([Float]) -> Void)? = nil) async {
        wanted = true
        guard await load(), wanted else { return }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            report.yield(.failed("Clear Dive may not use the microphone. Allow it in System Settings, under Privacy & Security."))
            return
        }
        // The recognizer holds one sentence, so a session that was stopped has to let go of it first.
        if microphone == nil { await listening?.value }
        guard wanted, microphone == nil else { return }

        session += 1
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let converter = SpeechConverter()
        let microphone = Microphone(
            onAudio: {
                let samples = converter.convert($0)
                tape?(samples)
                feed.yield(samples)
            },
            onFailure: { [session] reason in Task { await self.fail(reason, in: session) } })
        self.microphone = microphone
        listening = Task(priority: .userInitiated) { [session] in await listen(to: audio, in: session) }
        microphone.start()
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

    private func loadModels() async -> Bool {
        report.yield(.loading(0))
        do {
            let folder = URL.applicationSupportDirectory.appending(path: "Clear Dive/models")
            let reported = OSAllocatedUnfairLock(initialState: 0)
            try await recognizer.loadModels(to: folder) { [report] progress in
                // FluidAudio counts the download as the first half and reports nothing after it.
                let percent = min(Int(progress.fractionCompleted * 200), 99)
                reported.withLock { last in
                    guard percent > last else { return }
                    last = percent
                    report.yield(.loading(Double(percent) / 100))
                }
            }
            report.yield(.loading(1))
            return true
        } catch {
            report.yield(.failed("The speech models could not be loaded. \(error.localizedDescription)"))
            return false
        }
    }

    private func listen(to audio: AsyncStream<[Float]>, in session: Int) async {
        var turns = SpeechTurns()
        var text = ""
        // The recognizer misses a short first word unless it hears the moment before it.
        var recent: [Float] = []
        var sound: [Float] = []
        var wasSpeaking = false
        do {
            try await recognizer.reset()
            for await samples in audio where !samples.isEmpty {
                recent = (recent + samples).suffix(SpeechTurns.sampleRate)
                let step = turns.hear(samples, text: text)
                switch step {
                case .waiting:
                    break
                case .quiet:
                    sound = []
                    try await recognizer.reset()
                    report.yield(.quiet)
                case .speaking:
                    let new = wasSpeaking ? samples : recent
                    sound += new
                    let newText = try await recognize(new)
                    guard !Task.isCancelled else { return }
                    if newText != text { report.yield(.hearing(newText)) }
                    text = newText
                case .ended(let silence):
                    sound += samples
                    _ = try await recognize(samples)
                    let sentence = try await recognizer.finish()
                    guard !Task.isCancelled else { return }
                    if !sentence.isEmpty {
                        turns.heardWords()
                        report.yield(.said(sentence, sound))
                    }
                    try await recognizer.reset()
                    text = ""
                    sound = []
                    recent = recent.suffix(silence)
                }
                wasSpeaking = step == .speaking
            }
        } catch {
            fail("Speech recognition stopped. \(error.localizedDescription)", in: session)
        }
    }

    private func recognize(_ samples: [Float]) async throws -> String {
        try await recognizer.appendAudio(SpeechConverter.buffer(of: samples))
        try await recognizer.processBufferedAudio()
        return await recognizer.getPartialTranscript()
    }
}

/// Turns buffers from any input device into the 16 kHz mono samples the recognizer needs.
/// It keeps its converter between buffers, so there is no click where two of them meet.
/// Only the thread that delivers the audio calls `convert`.
final class SpeechConverter: @unchecked Sendable {
    private static let format = AVAudioFormat(standardFormatWithSampleRate: Double(SpeechTurns.sampleRate), channels: 1)!
    private var converter: AVAudioConverter?

    func convert(_ input: AVAudioPCMBuffer) -> [Float] {
        guard let buffer = Self.mono(input) else { return [] }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: Self.format)
        }
        let ratio = Self.format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 256
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { return [] }
        var unread: AVAudioPCMBuffer? = buffer
        converter.convert(to: output, error: nil) { _, status in
            defer { unread = nil }
            status.pointee = unread == nil ? .noDataNow : .haveData
            return unread
        }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }

    /// Adds all channels up. An audio interface has many, with a voice on only one of them, and
    /// AVAudioConverter makes silence of more than two.
    private static func mono(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.format.channelCount > 1 else { return buffer }
        guard let channels = buffer.floatChannelData,
              let format = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1),
              let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameCapacity) else { return nil }
        mono.frameLength = buffer.frameLength
        let sum = mono.floatChannelData![0]
        for frame in 0..<Int(buffer.frameLength) {
            sum[frame] = (0..<Int(buffer.format.channelCount)).reduce(0) { $0 + channels[$1][frame * buffer.stride] }
        }
        return mono
    }

    static func buffer(of samples: [Float]) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        return buffer
    }
}
