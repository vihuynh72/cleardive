import AVFoundation
import DiveCore

/// The Mac's current input device. It is open only between `start` and `stop`, and it
/// opens again by itself when the device changes.
final class Microphone: SoundSource, @unchecked Sendable {
    // Opening a device blocks for a while, so it happens here and not on the main thread.
    // Everything that changes is touched only on this queue.
    private let queue = DispatchQueue(label: "app.cleardive.microphone", qos: .userInteractive)
    private let onAudio: @Sendable ([Float], Double) -> Void
    private let onFailure: @Sendable (String) -> Void
    private var wanted = false
    private var engine: AVAudioEngine?
    private var timer: DispatchSourceTimer?
    private var changeWatch: NSObjectProtocol?
    /// Whether sound has arrived since somebody last looked.
    private var hasHeard = false

    /// `onAudio` gets everything the microphone hears, as one channel, and its sample rate.
    init(onAudio: @escaping @Sendable ([Float], Double) -> Void, onFailure: @escaping @Sendable (String) -> Void) {
        self.onAudio = onAudio
        self.onFailure = onFailure
    }

    func start() {
        queue.async {
            self.wanted = true
            self.open(triesLeft: 5)
        }
    }

    func stop() {
        queue.async {
            self.wanted = false
            self.close()
        }
    }

    /// Tries more than once, because a device that was just connected is not ready at once.
    private func open(triesLeft: Int) {
        guard wanted, engine == nil else { return }
        guard triesLeft > 0 else {
            return onFailure("The microphone did not open. Check that one is connected.")
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let rate = input.outputFormat(forBus: 0).sampleRate
        if rate > 0 {
            let ring = SampleRing()
            // A tap would hold sound back until it has 100 ms of it. A sink gets it as soon as the device has it.
            let sink = AVAudioSinkNode { _, frames, sound in
                ring.write(sound, frames: Int(frames))
                return noErr
            }
            engine.attach(sink)
            engine.connect(input, to: sink, format: nil)
            self.engine = engine
            // Before the start, because a headset may change its format at that very moment.
            watchForChanges(of: engine)
            // With another rate than the device has by now, the engine would run and hear nothing.
            if (try? engine.start()) != nil, input.inputFormat(forBus: 0).sampleRate == rate {
                deliver(from: ring, rate: rate)
                return watchForSilence(of: engine, triesLeft: triesLeft)
            }
            close()
        }
        queue.asyncAfter(deadline: .now() + 0.3) { self.open(triesLeft: triesLeft - 1) }
    }

    private func deliver(from ring: SampleRing, rate: Double) {
        // What an earlier engine has heard says nothing about this one.
        hasHeard = false
        // Strict, or macOS slows it down while the app seems to do nothing.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(10))
        timer.setEventHandler { [self] in
            let samples = ring.take()
            guard !samples.isEmpty else { return }
            hasHeard = true
            onAudio(samples, rate)
        }
        timer.activate()
        self.timer = timer
    }

    /// An engine can go on running on a device that has gone away. Even a quiet room sends sound, so when
    /// none arrives for two seconds, it opens again.
    private func watchForSilence(of engine: AVAudioEngine, triesLeft: Int) {
        queue.asyncAfter(deadline: .now() + 2) { [weak self, weak engine] in
            guard let self, let engine, self.engine === engine else { return }
            if hasHeard {
                hasHeard = false
                return watchForSilence(of: engine, triesLeft: 5)
            }
            close()
            open(triesLeft: triesLeft - 1)
        }
    }

    private func watchForChanges(of engine: AVAudioEngine) {
        changeWatch = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            // An engine must not be released inside its own notification, so this waits a turn.
            self?.queue.async { self?.reopenIfStopped() }
        }
    }

    /// The engine stops itself when the device changes. One that still runs needs nothing.
    private func reopenIfStopped() {
        guard let engine, !engine.isRunning else { return }
        close()
        open(triesLeft: 5)
    }

    private func close() {
        changeWatch.map(NotificationCenter.default.removeObserver)
        changeWatch = nil
        engine?.stop()
        engine = nil
        timer?.cancel()
        timer = nil
    }
}
