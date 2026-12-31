import AppKit
import DiveCore
import SwiftUI

/// Takes the person through the permissions: a card in the notch is the way in, and from there a bar beside System Settings
/// says what to do and moves on by itself. It is done when control has been proven.
@MainActor
final class SetupGuide: ObservableObject {
    /// What it works with. Tests bring their own, so that they never touch the person's Mac.
    struct Parts {
        var fresh: @MainActor () async -> PermissionReport = Permissions.fresh
        var here: @MainActor () -> PermissionReport = Permissions.here
        var isMicrophoneUndecided: @MainActor () -> Bool = { Permissions.isMicrophoneUndecided }
        var ask: @MainActor (Permission) async -> Void = Permissions.ask
        var controlWorks: @MainActor () async -> Bool = Permissions.controlWorks
        var isSettingsInFront: @MainActor () -> Bool = { SystemSettings.window != nil }
        var isSettingsOpen: @MainActor () -> Bool = { SystemSettings.isOpen }
        var show: @MainActor (GuideStep?) -> Void = SettingsBar().show
        var defaults = UserDefaults.standard
        var second = Duration.seconds(1)
    }

    @Published private(set) var report = PermissionReport(text: "")
    /// Called before the card opens, because it covers whatever else the notch shows.
    var onOpen: () -> Void = {}
    /// Called at the end, when control has been proven. The first request can follow at once.
    var onReady: () -> Void = {}
    private let notch: NotchModel, parts: Parts
    private var guide: Task<Void, Never>?
    /// Reopening can only help when a permission arrived while this process ran, so it can never loop.
    private var sawMissing = false

    /// Kept on disk, because the app may be reopened halfway and must then go on.
    private var unfinished: Bool {
        get { parts.defaults.bool(forKey: "setupUnfinished") }
        set { parts.defaults.set(newValue, forKey: "setupUnfinished") }
    }

    /// Whether the person has begun and something is still missing. A click on the notch then goes on with it.
    var isUnderway: Bool { guide != nil }

    init(notch: NotchModel, parts: Parts = Parts()) { (self.notch, self.parts) = (notch, parts) }

    func openIfNeeded() {
        Task {
            // The first time an app really looks at the screen, and every month or so after that, macOS asks the person
            // once more. That is better now than in the middle of a request.
            if parts.here().allowed.contains(.screen) {
                let eyes = Eyes()
                try? await eyes.start()
                eyes.stop()
            }
            await check()
            // Reopened halfway, with the person still in System Settings.
            if unfinished, parts.isSettingsInFront() { return goOn() }
            if !unfinished, report.next == nil, await parts.controlWorks() { return }
            open()
        }
    }

    /// Shows the card, unless the person is past it.
    func open() {
        onOpen()
        guard !isUnderway else { return goOn() }
        Task {
            await check()
            if report.next == nil { goOn() } else { notch.state = .setup }
        }
    }

    /// Opens the list for the first permission that is missing, and again when it is called again.
    func goOn() {
        let isAgain = isUnderway
        unfinished = true
        closeCard()
        guide?.cancel()
        guide = Task { await run(isAgain: isAgain) }
    }

    func close() {
        guide?.cancel()
        guide = nil
        unfinished = false
        parts.show(nil)
        closeCard()
    }

    /// The notch can show something else by now.
    private func closeCard() { if notch.state == .setup || notch.state.isResting { notch.state = .asleep } }

    private func check() async {
        report = await parts.fresh()
        if report.next != nil { sawMissing = true }
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: parts.second * seconds) }

    private func step(for permission: Permission) -> GuideStep {
        let isAsked = permission == .microphone && parts.isMicrophoneUndecided()
        let advice = report.advice(for: permission, overrideList: Permissions.hasOverrideList, isAsked: isAsked)
        return GuideStep(permission: permission, kind: isAsked ? .question : .list, words: advice.words, aside: advice.aside)
    }

    /// From one missing permission to the next, as they arrive.
    private func run(isAgain: Bool) async {
        var asked: Permission?, hasSeenSettings = false
        while !Task.isCancelled {
            // Before the check, so that a switch still counts when the window closes right after it.
            let wasInFront = parts.isSettingsInFront()
            hasSeenSettings = hasSeenSettings || wasInFront
            await check()
            if let asked, report.allowed.contains(asked), !Task.isCancelled {
                parts.show(GuideStep(permission: asked, kind: .done))
                await pause(1)
            }
            guard !Task.isCancelled else { return }
            guard let next = report.next else { return await finish() }
            if next == asked {
                parts.show(step(for: next))
            } else if asked == nil || !hasSeenSettings || parts.isSettingsInFront() {
                asked = next
                parts.show(step(for: next))
                await parts.ask(next)
                continue
            }
            // Whoever has left System Settings is not called back to it. And nothing changes without it, so the copies of
            // the app rest as well.
            await pause(0.5)
            while !Task.isCancelled, !wasInFront, !parts.isSettingsInFront() {
                // Known commands work without the screen, so whoever closes that list twice gets the notch back.
                if isAgain, hasSeenSettings, next == .screen, !parts.isSettingsOpen() { return close() }
                await pause(0.5)
            }
        }
    }

    private func finish() async {
        parts.show(nil)
        if parts.here().next != nil, sawMissing, await reopen() { return }
        // Each failed proof posts an event, so it is tried a few times and then left alone.
        var works = false
        for _ in 0..<3 where !works && parts.here().next == nil {
            works = await parts.controlWorks()
            if !works { await pause(0.5) }
        }
        guard !Task.isCancelled else { return }
        guide = nil
        if works { unfinished = false }
        guard notch.state.isResting else { return }
        if works { return onReady() }
        let trouble = NotchState.trouble("It is not ready yet. Quit Clear Dive and open it again")
        notch.state = trouble
        await pause(6)
        if notch.state == trouble { notch.state = .asleep }
    }

    /// Hands over to a new copy of the app, which gets the new answers.
    private func reopen() async -> Bool {
        sawMissing = false
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        // The person is in System Settings; the new copy must not take their keyboard.
        options.activates = false
        guard !Task.isCancelled,
              (try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options)) != nil
        else { return false }
        NSApp.terminate(nil)
        return true
    }
}

/// The way in: the first permission that is missing, and the corner of the notch grown into the block that opens its list.
struct SetupCard: View {
    let report: PermissionReport
    let setUp: () -> Void, later: () -> Void
    var isMicrophoneUndecided = Permissions.isMicrophoneUndecided
    @State private var isGrown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let permission = report.next ?? .control, isAsked = permission == .microphone && isMicrophoneUndecided
        ZStack(alignment: .topLeading) {
            Color.clear
            Text("Let it \(permission.ability)").font(Font(Ink.sans(16))).foregroundStyle(Ink.ink).baseline(21)
                .accessibilityAddTraits(.isHeader)
            Text(isAsked ? "macOS asks once" : "One switch in System Settings").baseline(40)
        }
        .padding(.leading, NotchFace.margin)
        .overlay(alignment: .bottomLeading) {
            Button("Later", action: later).padding(8).contentShape(.rect).padding(.leading, NotchFace.margin - 8)
                .alignmentGuide(.bottom) { $0[.lastTextBaseline] + 10 }
        }
        .font(Font(Ink.sans(13)))
        .foregroundStyle(Ink.muted)
        .overlay(alignment: .bottomTrailing) { block(isAsked ? "Go on" : "Open the list") }
        .overlay { count(permission.place) }
        .buttonStyle(.plain)
    }

    private func block(_ title: String) -> some View {
        Button(action: setUp) {
            ZStack(alignment: .topLeading) {
                Ink.lime
                Text(title).font(Font(Ink.sans(13, .semibold))).foregroundStyle(Ink.onLime).baseline(18.5).padding(.horizontal, 12)
                    .opacity(isGrown ? 1 : 0)
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(height: 28)
            .mask {
                GeometryReader { whole in
                    Block().frame(width: isGrown ? whole.size.width : 20, height: isGrown ? 28 : 20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
            .contentShape(.rect.inset(by: -6))
        }
        .onAppear { withAnimation(reduceMotion ? nil : .notch(0.16).delay(0.06)) { isGrown = true } }
    }

    /// Beside the camera, where the notch has its figures: 21 points below the edge of the screen, however high the notch is.
    private func count(_ place: String) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            Figure(text: place).baseline(21).padding(.leading, NotchFace.margin)
        }
        .visualEffect { view, place in view.offset(y: -place.frame(in: .global).minY) }
        .allowsHitTesting(false)
    }
}
