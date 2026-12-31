import CoreAudio
import DiveCore
import Foundation

/// The microphone that `InputDevice` picks. It is open only between `start` and `stop`, and it opens again by itself when
/// the device changes.
///
/// It talks to Core Audio itself. An `AVAudioEngine` first joins the microphone and the loudspeakers in a device of its own,
/// and with a headset on that took one to two seconds. This takes a twentieth of a second.
final class Microphone: SoundSource, @unchecked Sendable {
    // Opening a device blocks for a while, so it happens here and not on the main thread.
    // Everything that changes is touched only on this queue.
    private let queue = DispatchQueue(label: "app.cleardive.microphone", qos: .userInteractive)
    private let onAudio: @Sendable ([Float], Double) -> Void
    private let onFailure: @Sendable (String) -> Void
    private var wanted = false
    private var current: (device: InputDevice, reader: AudioDeviceIOProcID)?
    /// Counts how often a device was opened, so that a look that was meant for an earlier one does nothing.
    private var opened = 0
    private var timer: DispatchSourceTimer?, isCalm = false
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

    func calm(_ isCalm: Bool) {
        queue.async {
            self.isCalm = isCalm
            if let timer = self.timer { self.pace(timer) }
        }
    }

    private func pace(_ timer: DispatchSourceTimer) {
        timer.schedule(deadline: .now(), repeating: .milliseconds(isCalm ? 80 : 10), leeway: .milliseconds(isCalm ? 20 : 0))
    }

    /// Tries more than once, because a device that was just connected is not ready at once.
    private func open(triesLeft: Int) {
        guard wanted, current == nil else { return }
        guard triesLeft > 0 else {
            return onFailure("The microphone did not open. Check that one is connected.")
        }
        if let device = InputDevice.current {
            let ring = SampleRing()
            var reader: AudioDeviceIOProcID?
            AudioDeviceCreateIOProcIDWithBlock(&reader, device.id, nil) { _, sound, _, _, _ in ring.write(sound) }
            if let reader {
                current = (device, reader)
                opened += 1
                // A headset may change its sample rate at the very moment it starts. Then the next look opens it again.
                if AudioDeviceStart(device.id, reader) == noErr {
                    deliver(from: ring, rate: device.rate)
                    return watch(opened, triesLeft: triesLeft)
                }
                close()
            }
        }
        queue.asyncAfter(deadline: .now() + 0.3) { self.open(triesLeft: triesLeft - 1) }
    }

    private func deliver(from ring: SampleRing, rate: Double) {
        // What was heard by an earlier device says nothing about this one.
        hasHeard = false
        // Strict, or macOS slows it down while the app seems to do nothing.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        pace(timer)
        timer.setEventHandler { [self] in
            let samples = ring.take()
            guard !samples.isEmpty else { return }
            hasHeard = true
            onAudio(samples, rate)
        }
        timer.activate()
        self.timer = timer
    }

    /// Looks every two seconds whether this is still the right device, and whether it still sends. Even a quiet room has
    /// sound, so one that sends nothing has gone away.
    private func watch(_ number: Int, triesLeft: Int) {
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, let current, opened == number else { return }
            let isRight = InputDevice.current == current.device
            if hasHeard, isRight {
                hasHeard = false
                return watch(number, triesLeft: 5)
            }
            close()
            open(triesLeft: isRight ? triesLeft - 1 : 5)
        }
    }

    private func close() {
        if let (device, reader) = current {
            AudioDeviceStop(device.id, reader)
            AudioDeviceDestroyIOProcID(device.id, reader)
        }
        current = nil
        timer?.cancel()
        timer = nil
    }
}
