// Adapted from Reactor Cookbook, examples/bluediver/clients/macos/Sources/BlueDiver/PermissionGuide.swift
// (Apache-2.0, Copyright 2026 Reactor Technologies, Inc.). Changed: only the check in a child process is kept;
// the trust check follows macOS 27.3, and the microphone and a proof of control are new.
import AppKit
import AVFoundation
import DiveCore

/// Marks every event the app posts, so that it can tell its own events from the person's.
enum HandsMark {
    /// "DIVE" in ASCII.
    static let value: Int64 = 0x4449_5645
}

/// What macOS allows the app, and how to ask for more.
enum Permissions {
    static var hasOverrideList: Bool {
        if #available(macOS 27.3, *) { true } else { false }
    }

    /// What this process is allowed. It can be out of date: macOS fixes the screen answer when a process starts.
    static func here() -> PermissionReport {
        PermissionReport(
            trusted: AXIsProcessTrusted(), trustedForAll: trustedForAllApps(),
            canPost: CGPreflightPostEventAccess(),
            microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            screen: CGPreflightScreenCaptureAccess())
    }

    /// What a new process would be allowed, asked of a short-lived copy of the app.
    static func fresh() async -> PermissionReport {
        await Task.detached {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = Bundle.main.executableURL
            process.arguments = ["--permissions"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return PermissionReport(text: "") }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return PermissionReport(text: String(decoding: data, as: UTF8.self))
        }.value
    }

    /// Since macOS 27.3 the plain check is also true when only some apps were chosen.
    private static func trustedForAllApps() -> Bool {
        if #available(macOS 27.3, *) {
            return AXIsProcessTrustedWithOptions(
                [kAXTrustedCheckOptionTargetBundleIdentifier: kAXTrustedCheckTargetAllApplications] as CFDictionary)
        }
        return AXIsProcessTrusted()
    }

    /// Whether macOS will ask about the microphone by itself, because the person has not decided yet.
    static var isMicrophoneUndecided: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined }

    /// Puts the app into the list for a permission and opens the list. For the microphone macOS may ask instead. This then
    /// returns with the answer, and the list is only for a no.
    @MainActor static func ask(for permission: Permission) async {
        switch permission {
        case .control: CGRequestPostEventAccess()
        case .microphone: if isMicrophoneUndecided, await AVCaptureDevice.requestAccess(for: .audio) { return }
        case .screen: CGRequestScreenCaptureAccess()
        }
        openSettings(for: permission)
    }

    private static func openSettings(for permission: Permission) {
        let list = switch permission {
        case .control: "Privacy_Accessibility"
        case .microphone: "Privacy_Microphone"
        case .screen: "Privacy_ScreenCapture"
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(list)")!)
    }

    /// Posts a mouse-moved event where the pointer already is, and waits half a second for a tap to see it.
    @MainActor static func controlWorks() async -> Bool {
        final class Sight { var seen = false }
        let sight = Sight()
        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: 1 << CGEventType.mouseMoved.rawValue,
            callback: { _, _, event, info in
                if let info, event.getIntegerValueField(.eventSourceUserData) == HandsMark.value {
                    Unmanaged<Sight>.fromOpaque(info).takeUnretainedValue().seen = true
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(sight).toOpaque())
        guard let tap else { return false }
        // The tap holds a bare pointer to `sight`, so it must be gone before `sight` is.
        defer { withExtendedLifetime(sight) { CFMachPortInvalidate(tap) } }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)

        guard let place = CGEvent(source: nil)?.location,
              let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                 mouseCursorPosition: place, mouseButton: .left) else { return false }
        move.setIntegerValueField(.eventSourceUserData, value: HandsMark.value)
        move.post(tap: .cghidEventTap)
        for _ in 0..<25 where !sight.seen {
            try? await Task.sleep(for: .milliseconds(20))
        }
        return sight.seen
    }
}
