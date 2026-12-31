import AVFoundation
import Synchronization

/// The Mac's current input device. It is open only between `start` and `stop`, and it
/// opens again by itself when the device changes.
final class Microphone: @unchecked Sendable {
    // Opening a device blocks for a while, so it happens here and not on the main thread.
    // Everything that changes is touched only on this queue.
    private let queue = DispatchQueue(label: "app.cleardive.microphone", qos: .userInteractive)
    private let onAudio: @Sendable (AVAudioPCMBuffer) -> Void
    private let onFailure: @Sendable (String) -> Void
    private var wanted = false
    private var engine: AVAudioEngine?
    private var changeWatch: NSObjectProtocol?
    /// Whether a buffer has arrived since somebody last looked.
    private let hasHeard = Atomic(false)

    init(onAudio: @escaping @Sendable (AVAudioPCMBuffer) -> Void, onFailure: @escaping @Sendable (String) -> Void) {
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
        if input.outputFormat(forBus: 0).sampleRate > 0 {
            input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [self] buffer, _ in
                hasHeard.store(true, ordering: .relaxed)
                onAudio(buffer)
            }
            self.engine = engine
            // Before the start, because a headset may change its format at that very moment.
            watchForChanges(of: engine)
            if (try? engine.start()) != nil { return watchForSilence(of: engine, triesLeft: triesLeft) }
            close()
        }
        queue.asyncAfter(deadline: .now() + 0.3) { self.open(triesLeft: triesLeft - 1) }
    }

    /// An engine can go on running on a device that has gone away. Even a quiet room sends buffers, so when
    /// none arrive for two seconds, it opens again.
    private func watchForSilence(of engine: AVAudioEngine, triesLeft: Int) {
        queue.asyncAfter(deadline: .now() + 2) { [weak self, weak engine] in
            guard let self, let engine, self.engine === engine else { return }
            if hasHeard.exchange(false, ordering: .relaxed) { return watchForSilence(of: engine, triesLeft: 5) }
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
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}
