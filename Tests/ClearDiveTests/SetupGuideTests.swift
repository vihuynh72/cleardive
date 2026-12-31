import DiveCore
import Foundation
import Testing
@testable import ClearDive

/// The way through the permissions on a pretend Mac. Nothing opens, and nobody is asked.
@MainActor @Suite struct SetupGuideTests {
    private final class Memory: UserDefaults {
        private var isUnfinished = false
        override func bool(forKey key: String) -> Bool { isUnfinished }
        override func set(_ value: Bool, forKey key: String) { isUnfinished = value }
    }

    @MainActor private final class Stage {
        var allowed: Set<Permission> = [], isInFront = false, isOpen = false, works = true
        private(set) var asked: [Permission] = [], shown: [GuideStep?] = [], checks = 0, isReady = false
        let notch = NotchModel(), defaults = Memory()
        private(set) var guide: SetupGuide!

        init() {
            guide = SetupGuide(notch: notch, parts: .init(
                fresh: { [unowned self] in checks += 1; return report }, here: { [unowned self] in report },
                isMicrophoneUndecided: { true }, ask: { [unowned self] in asked.append($0) }, controlWorks: { [unowned self] in works },
                isSettingsInFront: { [unowned self] in isInFront }, isSettingsOpen: { [unowned self] in isOpen },
                show: { [unowned self] in shown.append($0) }, defaults: defaults, second: .milliseconds(20)))
            guide.onReady = { [unowned self] in isReady = true }
        }

        private var report: PermissionReport { PermissionReport(text: allowed.map(\.rawValue).joined(separator: " ")) }
        func settings(_ isThere: Bool) { (isInFront, isOpen) = (isThere, isThere) }

        /// Whether it becomes true within three seconds.
        func soon(_ isTrue: () -> Bool) async -> Bool {
            for _ in 0..<600 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) }
            return isTrue()
        }

        /// Many times as long as anything takes here.
        func wait() async { try? await Task.sleep(for: .milliseconds(200)) }
    }

    @Test func goesFromListToListByItself() async {
        let stage = Stage()
        stage.guide.openIfNeeded()
        #expect(await stage.soon { stage.notch.state == .setup })
        #expect(stage.asked.isEmpty && !stage.guide.isUnderway)
        stage.guide.goOn()
        #expect(stage.notch.state == .asleep)
        #expect(await stage.soon { stage.asked == [.control] })
        stage.settings(true)
        for (index, permission) in Permission.allCases.enumerated() {
            #expect(await stage.soon { stage.asked.count == index + 1 && stage.shown.last??.permission == permission })
            #expect(stage.asked.last == permission && stage.shown.last??.kind == (permission == .microphone ? .question : .list))
            stage.allowed.insert(permission)
            #expect(await stage.soon { stage.shown.contains(GuideStep(permission: permission, kind: .done)) })
        }
        #expect(await stage.soon { stage.isReady })
        #expect(stage.shown.last == .some(nil) && !stage.guide.isUnderway && stage.notch.state == .asleep)
    }

    /// The microphone opens at the end of the setup, and not for somebody who only looks.
    @Test func saysWhenEverythingIsAllowedAlready() async {
        let stage = Stage()
        stage.allowed = Set(Permission.allCases)
        stage.guide.open()
        #expect(await stage.soon { stage.notch.state == .did("Everything is allowed") })
        #expect(await stage.soon { stage.notch.state == .asleep })
        #expect(!stage.isReady && !stage.guide.isUnderway && stage.asked.isEmpty)
    }

    @Test func restsWhileSystemSettingsIsAwayAndGoesOnWithAClick() async {
        let stage = Stage()
        stage.settings(true)
        stage.guide.goOn()
        #expect(await stage.soon { stage.asked == [.control] })
        await stage.wait()
        // A switch that is turned on just before the window closes still counts, but nobody who has left is called back.
        stage.allowed = [.control]
        stage.settings(false)
        #expect(await stage.soon { stage.shown.last == GuideStep(permission: .control, kind: .done) })
        let checks = stage.checks
        await stage.wait()
        #expect(stage.checks == checks && stage.asked == [.control] && stage.guide.isUnderway)
        stage.guide.open()
        #expect(await stage.soon { stage.asked == [.control, .microphone] })
        #expect(stage.notch.state == .asleep)
        stage.guide.close()
    }

    @Test func whoeverClosesTheLastListTwiceGetsTheNotchBack() async {
        let stage = Stage()
        stage.allowed = [.control, .microphone]
        stage.settings(true)
        stage.guide.goOn()
        #expect(await stage.soon { stage.asked == [.screen] })
        stage.settings(false)
        await stage.wait()
        #expect(stage.guide.isUnderway)
        stage.settings(true)
        stage.guide.open()
        #expect(await stage.soon { stage.asked == [.screen, .screen] })
        stage.settings(false)
        #expect(await stage.soon { !stage.guide.isUnderway })
    }

    @Test func saysWhatToDoWhenNothingArrivesInTheEnd() async {
        let stage = Stage()
        (stage.allowed, stage.works) = (Set(Permission.allCases), false)
        stage.guide.goOn()
        #expect(await stage.soon { stage.notch.state == .trouble("It is not ready yet. Quit Clear Dive and open it again") })
        #expect(await stage.soon { stage.notch.state == .asleep })
        // The next start goes on from here.
        #expect(!stage.isReady && stage.defaults.bool(forKey: "setupUnfinished"))
    }

    @Test func goesOnWithoutTheCardAfterItWasReopened() async {
        let stage = Stage()
        stage.defaults.set(true, forKey: "setupUnfinished")
        stage.allowed = [.control, .microphone]
        stage.settings(true)
        stage.guide.openIfNeeded()
        #expect(await stage.soon { stage.asked == [.screen] })
        #expect(stage.notch.state == .asleep)
        stage.guide.close()
    }
}
