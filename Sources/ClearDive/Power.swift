import Foundation
import IOKit.ps
import ServiceManagement

/// What a job needs from this Mac for a whole night.
enum Power {
    /// How full the battery is, from 0 to 1. Nil while the Mac is plugged in, or has none.
    static var battery: Double? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPMBatteryPowerKey,
              let source = (IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef])?.first,
              let about = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
              let now = about[kIOPSCurrentCapacityKey] as? Double, let all = about[kIOPSMaxCapacityKey] as? Double, all > 0 else { return nil }
        return now / all
    }

    /// Whether it falls asleep when somebody closes the lid. Some tools that keep a Mac awake have switched that off.
    static var sleepsWhenClosed: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { IOObjectRelease(root) }
        func flag(_ name: String) -> Bool { IORegistryEntryCreateCFProperty(root, name as CFString, nil, 0)?.takeRetainedValue() as? Bool ?? false }
        return flag("AppleClamshellCausesSleep") && !flag("SleepDisabled")
    }

    /// What the person can do before they leave. Nil when all is well.
    static func advice(battery: Double? = battery, sleepsWhenClosed: Bool = sleepsWhenClosed) -> String? {
        switch (battery != nil, sleepsWhenClosed) {
        case (true, true): "Plug the Mac in and leave the lid open, and it works all night"
        case (true, false): "Plug the Mac in, and it works all night"
        case (false, true): "Leave the lid open, and it works all night"
        case (false, false): nil
        }
    }

    /// While a job goes on, macOS opens the app again when it has gone: every five minutes after a crash, and once the person
    /// has logged in after a restart of the Mac. The agent for that lies in the app, see `build.sh`.
    static func reopensApp(_ isNeeded: Bool) {
        let agent = SMAppService.agent(plistName: "app.cleardive.keeper.plist")
        if isNeeded, agent.status != .enabled { try? agent.register() }
        if !isNeeded, agent.status == .enabled { try? agent.unregister() }
    }
}
