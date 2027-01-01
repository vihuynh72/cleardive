import AppKit
import CoreAudio
import IOKit

/// A microphone that is connected to this Mac.
struct InputDevice: Equatable {
    let id: AudioObjectID
    /// Stays the same when the device is connected again, unlike the `id`.
    let uid, name: String
    /// In samples a second.
    var rate = 48_000.0
    var isBuiltIn = false, isBluetooth = false
    /// The phone, which would light up for it, or a program that passes for a microphone. Only for somebody who chooses it.
    var isLent = false
    /// Whether macOS uses it unless an app says otherwise.
    var isStandard = false

    /// The `uid` of the one that the person has chosen in the menu.
    static let setting = "microphone"

    static var all: [InputDevice] {
        let system = AudioHardwareSystem.shared, standard = (try? system.defaultInputDevice)?.id
        return ((try? system.devices) ?? []).compactMap { device in
            guard (try? device.canBeDefaultInputDevice) == true, let uid = try? device.uid, let name = try? device.name else { return nil }
            let way = try? device.transportType
            guard let rate = try? device.nominalSampleRate, rate > 0 else { return nil }
            return InputDevice(id: device.id, uid: uid, name: name, rate: rate, isBuiltIn: way == kAudioDeviceTransportTypeBuiltIn,
                               isBluetooth: way == kAudioDeviceTransportTypeBluetooth || way == kAudioDeviceTransportTypeBluetoothLE,
                               isLent: way.map(lent.contains) ?? false,
                               isStandard: device.id == standard)
        }
    }

    private static let lent = [kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate,
                               kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless]

    /// With the lid closed macOS cuts it off, and it still looks like one that works.
    var isDeaf: Bool { isBuiltIn && Self.isLidClosed }

    /// Why nobody can be heard now. Nil when somebody can.
    static var deafness: String? { current.map { $0.isDeaf ? "The lid is closed" : nil } ?? "There is no microphone" }

    /// Whether another app plays something, which can pass for somebody who speaks.
    static var isDrownedOut: Bool {
        ((try? AudioHardwareSystem.shared.processes) ?? []).contains { (try? $0.isRunningOutput) == true && (try? $0.pid) != getpid() }
    }

    /// Whether another app listens too, as in a call. Then the person talks to somebody else.
    static var isUsedElsewhere: Bool { !listeners.isEmpty }

    /// Those apps by their names.
    static var usersElsewhere: [String] {
        // A browser listens through a helper.
        let names = listeners.compactMap { id in callers[id] ?? running(id.components(separatedBy: ".helper")[0]).first?.localizedName }
        return Set(names).sorted()
    }

    private static var listeners: [String] {
        ((try? AudioHardwareSystem.shared.processes) ?? []).filter { (try? $0.isRunningInput) == true && (try? $0.pid) != getpid() }
            .compactMap { try? $0.bundleID }.filter(isApp)
    }

    /// macOS listens too, for "Siri" and for the sounds around, and that is no call. Nor is it one to dictate into an app that says so.
    static func isApp(_ id: String) -> Bool {
        guard id.hasPrefix("com.apple.") else { return !id.isEmpty && id != Listener.dictation }
        return callers[id] != nil || running(id).contains { $0.activationPolicy == .regular }
    }

    /// The parts of macOS that listen for an app.
    private static let callers = ["com.apple.avconferenced": "FaceTime", "com.apple.WebKit.GPU": "Safari"]

    private static func running(_ id: String) -> [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: id) }

    /// The one to listen with now.
    static var current: InputDevice? { pick(from: all, chosen: UserDefaults.standard.string(forKey: setting), isLidClosed: isLidClosed) }

    /// A Bluetooth headset needs a second or two to switch its microphone on, and from then on all
    /// that plays in it sounds like a phone call. So the Mac listens with its own, unless its lid is closed.
    static func pick(from all: [InputDevice], chosen: String?, isLidClosed: Bool = isLidClosed) -> InputDevice? {
        let all = isLidClosed && all.contains { !$0.isBuiltIn && (!$0.isLent || $0.uid == chosen) } ? all.filter { !$0.isBuiltIn } : all
        let standard = all.first(where: \.isStandard) ?? all.first { isLidClosed && !$0.isLent }
        return all.first { $0.uid == chosen }
            ?? (standard?.isBluetooth == true && !isLidClosed ? all.first(where: \.isBuiltIn) : nil) ?? standard
    }

    private static var isLidClosed: Bool {
        let power = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { IOObjectRelease(power) }
        return IORegistryEntryCreateCFProperty(power, "AppleClamshellState" as CFString, nil, 0)?.takeRetainedValue() as? Bool == true
    }
}
